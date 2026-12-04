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

import java.math.BigDecimal;
import java.util.UUID;
import java.util.concurrent.*;

import static org.junit.jupiter.api.Assertions.*;

@SpringBootTest
@ActiveProfiles("test")
class TransferConcurrencyIntegrationTest {

    @Autowired
    private TransferService transferService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private BankAccountRepository accountRepository;

    @Test
    void shouldPreventDoubleSpending() throws Exception {

        User user = userRepository.save(
            new User(
                "Concurrent User",
                "concurrent-" + UUID.randomUUID() + "@example.com"
            )
        );

        BankAccount sender = accountRepository.save(
            new BankAccount(user, new BigDecimal("1000.00"))
        );

        BankAccount receiver = accountRepository.save(
            new BankAccount(user, new BigDecimal("0.00"))
        );

        CreateTransferRequest request = new CreateTransferRequest(
            sender.getId(),
            receiver.getId(),
            new BigDecimal("700.00")
        );

        ExecutorService executor = Executors.newFixedThreadPool(2);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);

        try {
            Callable<Boolean> task = () -> {
                ready.countDown();
                start.await();

                try {
                    transferService.transfer(request);
                    return true;
                } catch (org.springframework.web.server.ResponseStatusException e) {
                    if (e.getStatusCode().value() == 409) {
                        return false;
                    }
                    throw e;
                }
            };

            Future<Boolean> first = executor.submit(task);
            Future<Boolean> second = executor.submit(task);

            assertTrue(ready.await(5, TimeUnit.SECONDS));
            start.countDown();

            boolean result1 = first.get(10, TimeUnit.SECONDS);
            boolean result2 = second.get(10, TimeUnit.SECONDS);

            // Exactly one transfer must succeed.
            assertNotEquals(result1, result2);

            BankAccount senderAfter = accountRepository
                .findById(sender.getId()).orElseThrow();

            BankAccount receiverAfter = accountRepository
                .findById(receiver.getId()).orElseThrow();

            assertEquals(
                0,
                new BigDecimal("300.00")
                    .compareTo(senderAfter.getBalance())
            );

            assertEquals(
                0,
                new BigDecimal("700.00")
                    .compareTo(receiverAfter.getBalance())
            );

            assertEquals(
                0,
                new BigDecimal("1000.00").compareTo(
                    senderAfter.getBalance()
                        .add(receiverAfter.getBalance())
                )
            );

        } finally {
            start.countDown();
            executor.shutdownNow();
        }
    }
}