
package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateTransferRequest;
import gr.distributed.transactionlab.dto.TransferResponse;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;

import javax.sql.DataSource;

import java.math.BigDecimal;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;

@SpringBootTest
@ActiveProfiles({"distributed", "distributed-test"})
class DistributedTransferIntegrationTest {

    @Autowired
    private TransferOperations transferService;

    @Autowired
    private TestDistributedFailureInjector failureInjector;

    @Autowired
    @Qualifier("accountsDataSource")
    private DataSource accountsDataSource;

    @Autowired
    @Qualifier("transfersDataSource")
    private DataSource transfersDataSource;

    private JdbcTemplate accountsJdbc;
    private JdbcTemplate transfersJdbc;

    private Long userId;
    private Long senderId;
    private Long receiverId;
    private Long committedTransferId;

    @BeforeEach
    void setUp() {

        accountsJdbc = new JdbcTemplate(accountsDataSource);
        transfersJdbc = new JdbcTemplate(transfersDataSource);

        failureInjector.reset();

        String email = UUID.randomUUID() + "@test.local";

        userId = accountsJdbc.queryForObject(
                """
                INSERT INTO users (name, email)
                VALUES (?, ?)
                RETURNING id
                """,
                Long.class,
                "Distributed Test User",
                email
        );

        senderId = accountsJdbc.queryForObject(
                """
                INSERT INTO bank_accounts (user_id, balance)
                VALUES (?, ?)
                RETURNING id
                """,
                Long.class,
                userId,
                new BigDecimal("1000.00")
        );

        receiverId = accountsJdbc.queryForObject(
                """
                INSERT INTO bank_accounts (user_id, balance)
                VALUES (?, ?)
                RETURNING id
                """,
                Long.class,
                userId,
                new BigDecimal("500.00")
        );
    }

    @AfterEach
    void tearDown() {

        failureInjector.reset();

        // Delete only the transfer created by this test.
        if (committedTransferId != null) {
            transfersJdbc.update(
                    "DELETE FROM transfers WHERE id = ?",
                    committedTransferId
            );
        }

        // Delete only accounts created by this test.
        if (senderId != null) {
            accountsJdbc.update(
                    "DELETE FROM bank_accounts WHERE id = ?",
                    senderId
            );
        }

        if (receiverId != null) {
            accountsJdbc.update(
                    "DELETE FROM bank_accounts WHERE id = ?",
                    receiverId
            );
        }

        // Delete only the test user.
        if (userId != null) {
            accountsJdbc.update(
                    "DELETE FROM users WHERE id = ?",
                    userId
            );
        }
    }

    @Test
    void shouldCommitChangesInBothDatabases() {

        TransferResponse response = transferService.transfer(
                new CreateTransferRequest(
                        senderId,
                        receiverId,
                        new BigDecimal("100.00")
                )
        );

        assertNotNull(response);
        assertNotNull(response.id());

        committedTransferId = response.id();

        assertBalances("900.00", "600.00");

        assertEquals(
                1L,
                countTransfersForTestAccounts()
        );
    }

    @Test
    void shouldRollbackWhenFailureOccursAfterAccountsUpdate() {

        failureInjector.setFailurePoint(
                TestDistributedFailureInjector.FailurePoint
                        .AFTER_ACCOUNTS_UPDATE
        );

        assertThrows(
                RuntimeException.class,
                () -> transferService.transfer(
                        new CreateTransferRequest(
                                senderId,
                                receiverId,
                                new BigDecimal("100.00")
                        )
                )
        );

        // Both balances must remain unchanged.
        assertBalances("1000.00", "500.00");

        // No transfer must exist in DB2.
        assertEquals(
                0L,
                countTransfersForTestAccounts()
        );
    }

    @Test
    void shouldRollbackWhenFailureOccursAfterTransferInsert() {

        failureInjector.setFailurePoint(
                TestDistributedFailureInjector.FailurePoint
                        .AFTER_TRANSFER_INSERT
        );

        assertThrows(
                RuntimeException.class,
                () -> transferService.transfer(
                        new CreateTransferRequest(
                                senderId,
                                receiverId,
                                new BigDecimal("100.00")
                        )
                )
        );

        // DB1 must roll back both balance changes.
        assertBalances("1000.00", "500.00");

        // DB2 must roll back the inserted transfer.
        assertEquals(
                0L,
                countTransfersForTestAccounts()
        );
    }

    private void assertBalances(
            String expectedSender,
            String expectedReceiver) {

        BigDecimal senderBalance = accountsJdbc.queryForObject(
                "SELECT balance FROM bank_accounts WHERE id = ?",
                BigDecimal.class,
                senderId
        );

        BigDecimal receiverBalance = accountsJdbc.queryForObject(
                "SELECT balance FROM bank_accounts WHERE id = ?",
                BigDecimal.class,
                receiverId
        );

        assertNotNull(senderBalance);
        assertNotNull(receiverBalance);

        assertEquals(
                0,
                senderBalance.compareTo(
                        new BigDecimal(expectedSender)
                )
        );

        assertEquals(
                0,
                receiverBalance.compareTo(
                        new BigDecimal(expectedReceiver)
                )
        );
    }

    private long countTransfersForTestAccounts() {

        Long count = transfersJdbc.queryForObject(
                """
                SELECT COUNT(*)
                FROM transfers
                WHERE from_account_id = ?
                  AND to_account_id = ?
                """,
                Long.class,
                senderId,
                receiverId
        );

        assertNotNull(count);

        return count;
    }
}
