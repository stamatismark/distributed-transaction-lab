package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateTransferRequest;
import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.BankAccountRepository;
import gr.distributed.transactionlab.repository.TransferRepository;
import gr.distributed.transactionlab.repository.UserRepository;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.bean.override.mockito.MockitoSpyBean;

import java.math.BigDecimal;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.doThrow;

@SpringBootTest
@ActiveProfiles("test")
class TransferRollbackIntegrationTest {

    @Autowired
    private TransferService transferService;

    @MockitoSpyBean
    private TransferService spyTransferService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private BankAccountRepository accountRepository;

    @Autowired
    private TransferRepository transferRepository;

    @Test
    void shouldRollbackWhenFailureOccursAfterDebit() {

        User user = userRepository.save(
            new User(
                "Rollback User",
                "rollback-" + UUID.randomUUID() + "@example.com"
            )
        );

        BankAccount sender = accountRepository.save(
            new BankAccount(user, new BigDecimal("1000.00"))
        );

        BankAccount receiver = accountRepository.save(
            new BankAccount(user, new BigDecimal("500.00"))
        );

        long transfersBefore = transferRepository.count();

        doThrow(new RuntimeException("Simulated failure after debit"))
            .when(spyTransferService).afterDebit();

        CreateTransferRequest request = new CreateTransferRequest(
            sender.getId(),
            receiver.getId(),
            new BigDecimal("100.00")
        );

        assertThrows(
            RuntimeException.class,
            () -> transferService.transfer(request)
        );

        BankAccount senderAfter = accountRepository
            .findById(sender.getId()).orElseThrow();

        BankAccount receiverAfter = accountRepository
            .findById(receiver.getId()).orElseThrow();

        assertEquals(
            0,
            new BigDecimal("1000.00")
                .compareTo(senderAfter.getBalance())
        );

        assertEquals(
            0,
            new BigDecimal("500.00")
                .compareTo(receiverAfter.getBalance())
        );

        assertEquals(transfersBefore, transferRepository.count());
    }
}