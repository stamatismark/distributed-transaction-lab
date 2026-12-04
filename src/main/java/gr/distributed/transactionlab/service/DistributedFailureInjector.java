
package gr.distributed.transactionlab.service;

public interface DistributedFailureInjector {

    void afterAccountsUpdated();

    void afterTransferInserted();
}
