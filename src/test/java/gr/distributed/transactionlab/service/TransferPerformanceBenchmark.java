
package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateTransferRequest;
import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.BankAccountRepository;
import gr.distributed.transactionlab.repository.UserRepository;

import com.atomikos.jdbc.AtomikosDataSourceBean;
import com.zaxxer.hikari.HikariDataSource;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.boot.test.context.SpringBootTest;

import javax.sql.DataSource;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.LongAdder;

import static org.junit.jupiter.api.Assertions.*;

@SpringBootTest
class TransferPerformanceBenchmark {

    private static final BigDecimal AMOUNT =
            new BigDecimal("10.00");

    private static final BigDecimal INITIAL_BALANCE =
            new BigDecimal("10000.00");

    @Autowired
    private TransferOperations transferOperations;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private BankAccountRepository accountRepository;

    @Autowired
    private DataSource dataSource;

    @Autowired(required = false)
    @Qualifier("transfersDataSource")
    private DataSource transfersDataSource;

    @Test
    void measureConcurrentTransferPerformance() throws Exception {

        int threadCount =
                Integer.getInteger("benchmark.threads", 32);

        int transferCount =
                Integer.getInteger("benchmark.transfers", 50000);

        int accountCount =
                Integer.getInteger("benchmark.accounts", 100);

        int warmupCount =
                Integer.getInteger("benchmark.warmup", 2000);

        int expectedPoolSize =
                Integer.getInteger("benchmark.pool-size", 20);

        String accessPattern =
                System.getProperty("benchmark.pattern", "ring");

        assertTrue(threadCount > 0);
        assertTrue(transferCount > 0);
        assertTrue(accountCount >= 2);
        assertTrue(warmupCount >= 0);
        assertTrue(expectedPoolSize > 0);

        assertTrue(
                "ring".equals(accessPattern)
                        || "random".equals(accessPattern),
                "benchmark.pattern must be 'ring' or 'random', got: "
                        + accessPattern
        );

        boolean distributedMode =
                transferOperations instanceof DistributedTransferService;

        String mode = distributedMode
                ? "DISTRIBUTED - ATOMIKOS 2PC"
                : "SINGLE DATABASE";

        // ---------------------------------------------
        // BENCHMARK CONFIGURATION
        // ---------------------------------------------

        System.out.println("\n===== BENCHMARK CONFIGURATION =====");
        System.out.println("Mode: " + mode);
        System.out.println("Threads: " + threadCount);
        System.out.println("Transfers: " + transferCount);
        System.out.println("Accounts: " + accountCount);
        System.out.println("Warm-up: " + warmupCount);
        System.out.println("Expected pool size: " + expectedPoolSize);
        System.out.println("Access pattern: " + accessPattern);

        // ---------------------------------------------
        // VERIFY CONNECTION POOL CONFIGURATION
        // ---------------------------------------------

        if (distributedMode) {

            assertInstanceOf(
                    AtomikosDataSourceBean.class,
                    dataSource,
                    "Accounts datasource must use Atomikos"
            );

            assertNotNull(
                    transfersDataSource,
                    "Transfers XA datasource is missing"
            );

            assertInstanceOf(
                    AtomikosDataSourceBean.class,
                    transfersDataSource,
                    "Transfers datasource must use Atomikos"
            );

            AtomikosDataSourceBean accountsXA =
                    (AtomikosDataSourceBean) dataSource;

            AtomikosDataSourceBean transfersXA =
                    (AtomikosDataSourceBean) transfersDataSource;

            int accountsPoolSize =
                    accountsXA.getMaxPoolSize();

            int transfersPoolSize =
                    transfersXA.getMaxPoolSize();

            System.out.println(
                    "Accounts XA pool size: " + accountsPoolSize
            );

            System.out.println(
                    "Transfers XA pool size: " + transfersPoolSize
            );

            assertEquals(
                    expectedPoolSize,
                    accountsPoolSize,
                    "Accounts XA pool size does not match requested size"
            );

            assertEquals(
                    expectedPoolSize,
                    transfersPoolSize,
                    "Transfers XA pool size does not match requested size"
            );

            System.out.println(
                    "XA connection pool configuration: VERIFIED"
            );

        } else {

            assertInstanceOf(
                    HikariDataSource.class,
                    dataSource,
                    "Single DB datasource must use HikariCP"
            );

            HikariDataSource hikari =
                    (HikariDataSource) dataSource;

            int actualPoolSize =
                    hikari.getMaximumPoolSize();

            System.out.println(
                    "Single DB pool size: " + actualPoolSize
            );

            assertEquals(
                    expectedPoolSize,
                    actualPoolSize,
                    "Single DB pool size does not match requested size"
            );

            System.out.println(
                    "Connection pool configuration: VERIFIED"
            );
        }

        // ---------------------------------------------
        // CREATE BENCHMARK DATA
        // ---------------------------------------------

        User user = userRepository.save(
                new User(
                        "Benchmark User",
                        "benchmark-" + UUID.randomUUID()
                                + "@example.com"
                )
        );

        List<Long> accountIds = new ArrayList<>();

        for (int i = 0; i < accountCount; i++) {

            BankAccount account = accountRepository.save(
                    new BankAccount(user, INITIAL_BALANCE)
            );

            accountIds.add(account.getId());
        }

        BigDecimal initialTotal = INITIAL_BALANCE.multiply(
                BigDecimal.valueOf(accountCount)
        );

        // ---------------------------------------------
        // WARM-UP
        // ---------------------------------------------

        System.out.println("Starting warm-up...");

        runWarmup(
                accountIds,
                accountCount,
                warmupCount,
                threadCount,
                accessPattern
        );

        System.out.println("Warm-up completed.");

        // ---------------------------------------------
        // MEASURED EXECUTION
        // ---------------------------------------------

        ExecutorService executor =
                Executors.newFixedThreadPool(threadCount);

        CountDownLatch ready =
                new CountDownLatch(threadCount);

        CountDownLatch start =
                new CountDownLatch(1);

        AtomicInteger nextTransfer =
                new AtomicInteger();

        AtomicInteger successful =
                new AtomicInteger();

        AtomicInteger failed =
                new AtomicInteger();

        LongAdder totalLatencyNs =
                new LongAdder();

        long[] latencies = new long[transferCount];

        List<Future<?>> futures = new ArrayList<>();

        try {

            for (int worker = 0; worker < threadCount; worker++) {

                futures.add(executor.submit(() -> {

                    ready.countDown();
                    start.await();

                    while (true) {

                        int index = nextTransfer.getAndIncrement();

                        if (index >= transferCount) {
                            break;
                        }

                        int[] pair = selectAccountPair(
                                accessPattern,
                                index,
                                accountCount
                        );

                        CreateTransferRequest request =
                                new CreateTransferRequest(
                                        accountIds.get(pair[0]),
                                        accountIds.get(pair[1]),
                                        AMOUNT
                                );

                        long begin = System.nanoTime();

                        try {

                            transferOperations.transfer(request);
                            successful.incrementAndGet();

                        } catch (Exception e) {

                            int failures = failed.incrementAndGet();

                            if (failures <= 5) {
                                System.err.println(
                                        "Transfer failed: "
                                                + e.getMessage()
                                );
                            }

                        } finally {

                            long latency =
                                    System.nanoTime() - begin;

                            totalLatencyNs.add(latency);
                            latencies[index] = latency;
                        }
                    }

                    return null;
                }));
            }

            assertTrue(
                    ready.await(30, TimeUnit.SECONDS),
                    "Worker threads did not become ready"
            );

            long benchmarkStart = System.nanoTime();

            start.countDown();

            for (Future<?> future : futures) {
                future.get(60, TimeUnit.MINUTES);
            }

            long benchmarkEnd = System.nanoTime();

            // ---------------------------------------------
            // PERFORMANCE METRICS
            // ---------------------------------------------

            double durationSeconds =
                    (benchmarkEnd - benchmarkStart)
                            / 1_000_000_000.0;

            double throughput =
                    successful.get() / durationSeconds;

            double averageLatencyMs =
                    totalLatencyNs.sum()
                            / 1_000_000.0
                            / transferCount;

            double successRate =
                    successful.get() * 100.0 / transferCount;

            Arrays.sort(latencies);

            double p50 = percentile(latencies, 50);
            double p95 = percentile(latencies, 95);
            double p99 = percentile(latencies, 99);

            System.out.println(
                    "\n===== PERFORMANCE RESULTS ====="
            );

            System.out.println("Mode: " + mode);
            System.out.println("Threads: " + threadCount);
            System.out.println("Attempts: " + transferCount);
            System.out.println("Successful: " + successful.get());
            System.out.println("Failed: " + failed.get());

            System.out.printf(
                    "Duration: %.3f s%n",
                    durationSeconds
            );

            System.out.printf(
                    "Throughput: %.2f TPS%n",
                    throughput
            );

            System.out.printf(
                    "Average latency: %.2f ms%n",
                    averageLatencyMs
            );

            System.out.printf(
                    "P50 latency: %.2f ms%n",
                    p50
            );

            System.out.printf(
                    "P95 latency: %.2f ms%n",
                    p95
            );

            System.out.printf(
                    "P99 latency: %.2f ms%n",
                    p99
            );

            System.out.printf(
                    "Success rate: %.2f%%%n",
                    successRate
            );

            System.out.println(
                    "===============================\n"
            );

            // ---------------------------------------------
            // CORRECTNESS CHECKS
            // ---------------------------------------------

            assertEquals(
                    transferCount,
                    successful.get() + failed.get(),
                    "Transfer attempt count mismatch"
            );

            assertEquals(
                    transferCount,
                    successful.get(),
                    "Some benchmark transfers failed"
            );

            BigDecimal finalTotal = BigDecimal.ZERO;

            for (Long accountId : accountIds) {

                BankAccount account = accountRepository
                        .findById(accountId)
                        .orElseThrow();

                finalTotal = finalTotal.add(
                        account.getBalance()
                );
            }

            assertEquals(
                    0,
                    initialTotal.compareTo(finalTotal),
                    "Total account balance changed"
            );

            System.out.println(
                    "Balance consistency: VERIFIED"
            );

        } finally {

            start.countDown();
            executor.shutdownNow();
        }
    }

    // ---------------------------------------------
    // WARM-UP EXECUTION
    // ---------------------------------------------

    private void runWarmup(
            List<Long> accountIds,
            int accountCount,
            int warmupCount,
            int threadCount,
            String accessPattern
    ) throws Exception {

        ExecutorService executor =
                Executors.newFixedThreadPool(threadCount);

        List<Future<?>> futures = new ArrayList<>();

        try {

            for (int i = 0; i < warmupCount; i++) {

                final int index = i;

                futures.add(executor.submit(() -> {

                    int[] pair = selectAccountPair(
                            accessPattern,
                            index,
                            accountCount
                    );

                    transferOperations.transfer(
                            new CreateTransferRequest(
                                    accountIds.get(pair[0]),
                                    accountIds.get(pair[1]),
                                    AMOUNT
                            )
                    );

                    return null;
                }));
            }

            for (Future<?> future : futures) {
                future.get(30, TimeUnit.MINUTES);
            }

        } finally {

            executor.shutdownNow();
        }
    }

    // ---------------------------------------------
    // TRANSFER PAIR SELECTION
    // ---------------------------------------------

    /**
     * Selects the (from, to) account indices for one transfer.
     *
     * <p>{@code ring} (default) reproduces the historical workload:
     * {@code fromIndex = index % accountCount},
     * {@code toIndex = (index + 1) % accountCount}, so consecutive
     * transfers always share exactly one account.</p>
     *
     * <p>{@code random} picks two distinct accounts uniformly at random
     * per transfer (from is uniform over all accounts; to is uniform over
     * the remaining accountCount - 1 accounts).</p>
     */
    private static int[] selectAccountPair(
            String accessPattern,
            int index,
            int accountCount
    ) {

        if ("random".equals(accessPattern)) {

            ThreadLocalRandom random = ThreadLocalRandom.current();

            int fromIndex = random.nextInt(accountCount);

            int toIndex = random.nextInt(accountCount - 1);
            if (toIndex >= fromIndex) {
                toIndex++;
            }

            return new int[]{ fromIndex, toIndex };
        }

        return new int[]{
                index % accountCount,
                (index + 1) % accountCount
        };
    }

    // ---------------------------------------------
    // PERCENTILE CALCULATION
    // ---------------------------------------------

    private static double percentile(
            long[] sortedLatencies,
            int percentile
    ) {

        int index = (int) Math.ceil(
                percentile / 100.0 * sortedLatencies.length
        ) - 1;

        index = Math.max(
                0,
                Math.min(index, sortedLatencies.length - 1)
        );

        return sortedLatencies[index] / 1_000_000.0;
    }
}
