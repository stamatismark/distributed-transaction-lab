
package gr.distributed.transactionlab.service;

import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;

import java.util.concurrent.atomic.AtomicReference;

@Component
@Profile("distributed-test")
public class TestDistributedFailureInjector
        implements DistributedFailureInjector {

    public enum FailurePoint {
        NONE,
        AFTER_ACCOUNTS_UPDATE,
        AFTER_TRANSFER_INSERT
    }

    private final AtomicReference<FailurePoint> failurePoint =
            new AtomicReference<>(FailurePoint.NONE);

    public void setFailurePoint(FailurePoint point) {
        failurePoint.set(point);
    }

    public void reset() {
        failurePoint.set(FailurePoint.NONE);
    }

    @Override
    public void afterAccountsUpdated() {
        if (failurePoint.get() == FailurePoint.AFTER_ACCOUNTS_UPDATE) {
            throw new RuntimeException(
                    "Simulated failure after DB1 update"
            );
        }
    }

    @Override
    public void afterTransferInserted() {
        if (failurePoint.get() == FailurePoint.AFTER_TRANSFER_INSERT) {
            throw new RuntimeException(
                    "Simulated failure after DB2 insert"
            );
        }
    }
}
