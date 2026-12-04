
package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateTransferRequest;
import gr.distributed.transactionlab.dto.TransferResponse;
import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.repository.BankAccountRepository;

import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;

import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.jdbc.support.KeyHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import javax.sql.DataSource;

import java.sql.PreparedStatement;
import java.sql.Timestamp;
import java.time.Instant;

@Service
@Profile("distributed")
public class DistributedTransferService implements TransferOperations {

    private final BankAccountRepository accountRepository;
    private final JdbcTemplate transfersJdbc;
    private final DistributedFailureInjector failureInjector;

    @PersistenceContext
    private EntityManager entityManager;

    public DistributedTransferService(
            BankAccountRepository accountRepository,
            @Qualifier("transfersDataSource") DataSource transfersDataSource,
            DistributedFailureInjector failureInjector) {

        this.accountRepository = accountRepository;
        this.transfersJdbc = new JdbcTemplate(transfersDataSource);
        this.failureInjector = failureInjector;
    }

    @Override
    @Transactional(transactionManager = "transactionManager")
    public TransferResponse transfer(CreateTransferRequest request) {

        Long fromId = request.fromAccountId();
        Long toId = request.toAccountId();

        // Validate that source and destination are different.
        if (fromId.equals(toId)) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Cannot transfer to the same account"
            );
        }

        // Lock accounts in ascending ID order to reduce deadlocks.
        Long firstId = Math.min(fromId, toId);
        Long secondId = Math.max(fromId, toId);

        BankAccount first = accountRepository.findByIdForUpdate(firstId)
                .orElseThrow(() -> new ResponseStatusException(
                        HttpStatus.NOT_FOUND,
                        "Account not found: " + firstId
                ));

        BankAccount second = accountRepository.findByIdForUpdate(secondId)
                .orElseThrow(() -> new ResponseStatusException(
                        HttpStatus.NOT_FOUND,
                        "Account not found: " + secondId
                ));

        BankAccount sender = fromId.equals(firstId) ? first : second;
        BankAccount receiver = toId.equals(firstId) ? first : second;

        // Validate available balance.
        if (sender.getBalance().compareTo(request.amount()) < 0) {
            throw new ResponseStatusException(
                    HttpStatus.CONFLICT,
                    "Insufficient funds"
            );
        }

        // =====================================================
        // STEP 1: Update balances in PostgreSQL DB1
        // =====================================================

        sender.withdraw(request.amount());
        receiver.deposit(request.amount());

        // Flush SQL updates to DB1 without committing.
        entityManager.flush();

        // Simulate a failure after DB1 updates if configured.
        failureInjector.afterAccountsUpdated();

        // =====================================================
        // STEP 2: Insert transfer record in PostgreSQL DB2
        // =====================================================

        Instant createdAt = Instant.now();

        String sql = """
                INSERT INTO transfers
                    (from_account_id, to_account_id, amount, created_at)
                VALUES (?, ?, ?, ?)
                """;

        KeyHolder keyHolder = new GeneratedKeyHolder();

        transfersJdbc.update(connection -> {

            PreparedStatement ps = connection.prepareStatement(
                    sql,
                    new String[]{"id"}
            );

            ps.setLong(1, sender.getId());
            ps.setLong(2, receiver.getId());
            ps.setBigDecimal(3, request.amount());
            ps.setTimestamp(4, Timestamp.from(createdAt));

            return ps;

        }, keyHolder);

        Number generatedId = keyHolder.getKey();

        if (generatedId == null) {
            throw new IllegalStateException(
                    "Transfer ID was not generated"
            );
        }

        // Simulate a failure after DB2 insert if configured.
        failureInjector.afterTransferInserted();

        // =====================================================
        // STEP 3: Return response
        // =====================================================

        // Atomikos coordinates the distributed transaction commit
        // after this method completes successfully.

        return new TransferResponse(
                generatedId.longValue(),
                sender.getId(),
                receiver.getId(),
                request.amount(),
                createdAt
        );
    }
}
