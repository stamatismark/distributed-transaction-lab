package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateTransferRequest;
import gr.distributed.transactionlab.dto.TransferResponse;
import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.BankAccountRepository;
import gr.distributed.transactionlab.repository.TransferRepository;
import gr.distributed.transactionlab.repository.UserRepository;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.HttpStatus;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.math.BigDecimal;

import static org.junit.jupiter.api.Assertions.*;

@SpringBootTest
@ActiveProfiles("test")
@Transactional
class TransferServiceIntegrationTest {

    @Autowired
    private TransferService transferService;

    @Autowired
    private UserRepository userRepository;

    @Autowired
    private BankAccountRepository accountRepository;

    @Autowired
    private TransferRepository transferRepository;

    @Test
    void shouldTransferMoneySuccessfully() {

        // 1. Create test user
        User user = userRepository.save(
            new User("Test User", "transfer-test@example.com")
        );

        // 2. Create accounts
        BankAccount sender = accountRepository.save(
            new BankAccount(user, new BigDecimal("1000.00"))
        );

        BankAccount receiver = accountRepository.save(
            new BankAccount(user, new BigDecimal("500.00"))
        );

        // 3. Execute transfer
        CreateTransferRequest request = new CreateTransferRequest(
            sender.getId(),
            receiver.getId(),
            new BigDecimal("100.00")
        );

        TransferResponse response = transferService.transfer(request);

        // 4. Verify response
        assertNotNull(response.id());

        assertEquals(sender.getId(), response.fromAccountId());
        assertEquals(receiver.getId(), response.toAccountId());

        assertEquals(
            0,
            new BigDecimal("100.00").compareTo(response.amount())
        );

        // 5. Verify balances
        assertEquals(
            0,
            new BigDecimal("900.00").compareTo(sender.getBalance())
        );

        assertEquals(
            0,
            new BigDecimal("600.00").compareTo(receiver.getBalance())
        );

        // 6. Verify transfer record
        assertEquals(1, transferRepository.count());

        // 7. Verify total balance
        BigDecimal total = sender.getBalance()
            .add(receiver.getBalance());

        assertEquals(
            0,
            new BigDecimal("1500.00").compareTo(total)
        );
    }

    @Test
void shouldRejectTransferWhenInsufficientFunds() {

    User user = userRepository.save(
        new User("Insufficient User", "insufficient@example.com")
    );

    BankAccount sender = accountRepository.save(
        new BankAccount(user, new BigDecimal("1000.00"))
    );

    BankAccount receiver = accountRepository.save(
        new BankAccount(user, new BigDecimal("500.00"))
    );

    CreateTransferRequest request = new CreateTransferRequest(
        sender.getId(),
        receiver.getId(),
        new BigDecimal("2000.00")
    );

    ResponseStatusException exception = assertThrows(
        ResponseStatusException.class,
        () -> transferService.transfer(request)
    );

    assertEquals(HttpStatus.CONFLICT, exception.getStatusCode());

    assertEquals(
        0,
        new BigDecimal("1000.00").compareTo(sender.getBalance())
    );

    assertEquals(
        0,
        new BigDecimal("500.00").compareTo(receiver.getBalance())
    );

    assertEquals(0, transferRepository.count());
}

@Test
void shouldRejectTransferWhenAccountDoesNotExist() {

    User user = userRepository.save(
        new User("Missing User", "missing@example.com")
    );

    BankAccount sender = accountRepository.save(
        new BankAccount(user, new BigDecimal("1000.00"))
    );

    CreateTransferRequest request = new CreateTransferRequest(
        sender.getId(),
        -999L,
        new BigDecimal("100.00")
    );

    ResponseStatusException exception = assertThrows(
        ResponseStatusException.class,
        () -> transferService.transfer(request)
    );

    assertEquals(HttpStatus.NOT_FOUND, exception.getStatusCode());

    assertEquals(
        0,
        new BigDecimal("1000.00").compareTo(sender.getBalance())
    );

    assertEquals(0, transferRepository.count());
}

@Test
void shouldRejectTransferToSameAccount() {

    User user = userRepository.save(
        new User("Same Account User", "same@example.com")
    );

    BankAccount account = accountRepository.save(
        new BankAccount(user, new BigDecimal("1000.00"))
    );

    CreateTransferRequest request = new CreateTransferRequest(
        account.getId(),
        account.getId(),
        new BigDecimal("100.00")
    );

    ResponseStatusException exception = assertThrows(
        ResponseStatusException.class,
        () -> transferService.transfer(request)
    );

    assertEquals(HttpStatus.BAD_REQUEST, exception.getStatusCode());

    assertEquals(
        0,
        new BigDecimal("1000.00").compareTo(account.getBalance())
    );

    assertEquals(0, transferRepository.count());
}
}