
package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateTransferRequest;
import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.BankAccountRepository;
import gr.distributed.transactionlab.repository.UserRepository;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;

import javax.sql.DataSource;
import com.zaxxer.hikari.HikariDataSource;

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
@ActiveProfiles("test")
class TransferPerformanceTest {

    @Autowired
    private TransferService transferService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private BankAccountRepository accountRepository;

    @Autowired
    private DataSource dataSource;

    // -------------------------------------------------
    // WARM-UP
    // -------------------------------------------------

    private void runWarmup(
            List<Long> accountIds,
            int accountCount,
            int warmupCount,
            int threadCount
    ) throws Exception {

        ExecutorService executor =
                Executors.newFixedThreadPool(threadCount);

        List<Future<?>> futures = new ArrayList<>();

        try {
            for (int i = 0; i < warmupCount; i++) {

                final int index = i;

                futures.add(executor.submit(() -> {

                    int fromIndex = index % accountCount;
                    int toIndex = (index + 1) % accountCount;

                    CreateTransferRequest request =
                            new CreateTransferRequest(
                                    accountIds.get(fromIndex),
                                    accountIds.get(toIndex),
                                    new BigDecimal("10.00")
                            );

                    transferService.transfer(request);

                    return null;
                }));
            }

            for (Future<?> future : futures) {
                future.get(60, TimeUnit.SECONDS);
            }

        } finally {
            executor.shutdownNow();
        }
    }

    // -------------------------------------------------
    // PERFORMANCE BENCHMARK
    // -------------------------------------------------

    @Test
    void measureConcurrentTransferPerformance() throws Exception {

        // Benchmark configuration
        int threadCount =
                Integer.getInteger("benchmark.threads", 32);

        int transferCount = 50000;
        int accountCount = 100;
        int warmupCount = 2000;

        // Verify HikariCP configuration
        HikariDataSource hikari =
                (HikariDataSource) dataSource;

        System.out.println(
                "Configured pool size: " + hikari.getMaximumPoolSize()
        );

        // -------------------------------------------------
        // CREATE TEST DATA
        // -------------------------------------------------

        User user = userRepository.save(
                new User(
                        "Performance User",
                        "performance-" + UUID.randomUUID() + "@example.com"
                )
        );

        List<Long> accountIds = new ArrayList<>();

        for (int i = 0; i < accountCount; i++) {

            BankAccount account = accountRepository.save(
                    new BankAccount(
                            user,
                            new BigDecimal("10000.00")
                    )
            );

            accountIds.add(account.getId());
        }

        BigDecimal initialTotal =
                new BigDecimal("10000.00")
                        .multiply(BigDecimal.valueOf(accountCount));

        // -------------------------------------------------
        // WARM-UP
        // -------------------------------------------------

        System.out.println("Starting warm-up...");

        runWarmup(
                accountIds,
                accountCount,
                warmupCount,
                threadCount
        );

        System.out.println("Warm-up completed.");

        // -------------------------------------------------
        // PREPARE CONCURRENT EXECUTION
        // -------------------------------------------------

        ExecutorService executor =
                Executors.newFixedThreadPool(threadCount);

        AtomicInteger successful = new AtomicInteger();
        AtomicInteger failed = new AtomicInteger();

        LongAdder totalLatencyNs = new LongAdder();

        // Store latency for every measured transfer
        long[] latencies = new long[transferCount];

        AtomicInteger latencyIndex = new AtomicInteger(0);

        CountDownLatch ready =
                new CountDownLatch(threadCount);

        CountDownLatch start =
                new CountDownLatch(1);

        List<Future<?>> futures = new ArrayList<>();

        try {

            // -------------------------------------------------
            // SUBMIT TRANSFER TASKS
            // -------------------------------------------------

            for (int i = 0; i < transferCount; i++) {

                final int index = i;

                futures.add(executor.submit(() -> {

                    if (index < threadCount) {
                        ready.countDown();
                        start.await();
                    }

                    int fromIndex = index % accountCount;
                    int toIndex = (index + 1) % accountCount;

                    CreateTransferRequest request =
                            new CreateTransferRequest(
                                    accountIds.get(fromIndex),
                                    accountIds.get(toIndex),
                                    new BigDecimal("10.00")
                            );

                    long begin = System.nanoTime();

                    try {

                        transferService.transfer(request);
                        successful.incrementAndGet();

                    } catch (Exception e) {

                        failed.incrementAndGet();

                    } finally {

                        long latency =
                                System.nanoTime() - begin;

                        totalLatencyNs.add(latency);

                        int position =
                                latencyIndex.getAndIncrement();

                        latencies[position] = latency;
                    }

                    return null;
                }));
            }

            // -------------------------------------------------
            // START BENCHMARK
            // -------------------------------------------------

            assertTrue(
                    ready.await(10, TimeUnit.SECONDS),
                    "Worker threads did not become ready"
            );

            long benchmarkStart = System.nanoTime();

            start.countDown();

            for (Future<?> future : futures) {
                future.get(60, TimeUnit.SECONDS);
            }

            long benchmarkEnd = System.nanoTime();

            // -------------------------------------------------
            // CALCULATE METRICS
            // -------------------------------------------------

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

            // Verify all latencies were recorded
            int recorded = latencyIndex.get();

            assertEquals(
                    transferCount,
                    recorded,
                    "Not all transfer latencies were recorded"
            );

            // Sort latency measurements
            Arrays.sort(latencies);

            // Calculate percentiles
            double p50 = percentile(latencies, 50);
            double p95 = percentile(latencies, 95);
            double p99 = percentile(latencies, 99);

            // -------------------------------------------------
            // PRINT RESULTS
            // -------------------------------------------------

            System.out.println(
                    "\n===== PERFORMANCE RESULTS ====="
            );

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

            // -------------------------------------------------
            // VERIFY TRANSACTION CORRECTNESS
            // -------------------------------------------------

            assertEquals(
                    transferCount,
                    successful.get() + failed.get()
            );

            // All transfers should succeed
            assertEquals(
                    transferCount,
                    successful.get()
            );

            // Verify total money is preserved
            BigDecimal finalTotal = BigDecimal.ZERO;

            for (Long accountId : accountIds) {

                BankAccount account = accountRepository
                        .findById(accountId)
                        .orElseThrow();

                finalTotal =
                        finalTotal.add(account.getBalance());
            }

            assertEquals(
                    0,
                    initialTotal.compareTo(finalTotal),
                    "Total account balance changed"
            );

        } finally {

            start.countDown();
            executor.shutdownNow();
        }
    }

    // -------------------------------------------------
    // LATENCY PERCENTILE CALCULATION
    // -------------------------------------------------

    private static double percentile(
            long[] sortedLatencies,
            int percentile
    ) {

        int index = (int) Math.ceil(
                percentile / 100.0 * sortedLatencies.length
        ) - 1;

        index = Math.max(0, index);

        return sortedLatencies[index] / 1_000_000.0;
    }
}
