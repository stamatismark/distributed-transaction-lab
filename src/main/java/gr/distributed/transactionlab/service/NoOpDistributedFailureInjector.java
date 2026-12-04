
package gr.distributed.transactionlab.service;

import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;

@Component
@Profile("distributed & !distributed-test")
public class NoOpDistributedFailureInjector
        implements DistributedFailureInjector {

    @Override
    public void afterAccountsUpdated() {
    }

    @Override
    public void afterTransferInserted() {
    }
}
