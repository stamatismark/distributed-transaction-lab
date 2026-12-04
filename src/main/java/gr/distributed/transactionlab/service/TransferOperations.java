package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateTransferRequest;
import gr.distributed.transactionlab.dto.TransferResponse;

public interface TransferOperations {

    TransferResponse transfer(CreateTransferRequest request);
}