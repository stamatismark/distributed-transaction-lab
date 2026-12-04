package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.*;
import gr.distributed.transactionlab.entity.*;
import gr.distributed.transactionlab.repository.*;

import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
@Profile("!distributed")
public class TransferService implements TransferOperations {

    private final BankAccountRepository accountRepository;
    private final TransferRepository transferRepository;

    protected void afterDebit() {
        // Extension point for failure-injection tests.
    }

    public TransferService(
            BankAccountRepository accountRepository,
            TransferRepository transferRepository) {
        this.accountRepository = accountRepository;
        this.transferRepository = transferRepository;
    }

    @Override
    @Transactional
    public TransferResponse transfer(CreateTransferRequest request) {

        Long fromId = request.fromAccountId();
        Long toId = request.toAccountId();

        if (fromId.equals(toId)) {
            throw new ResponseStatusException(
                HttpStatus.BAD_REQUEST, "Cannot transfer to the same account"
            );
        }

        Long firstId = Math.min(fromId, toId);
        Long secondId = Math.max(fromId, toId);

        BankAccount first = accountRepository.findByIdForUpdate(firstId)
            .orElseThrow(() -> new ResponseStatusException(
                HttpStatus.NOT_FOUND, "Account not found: " + firstId
            ));

        BankAccount second = accountRepository.findByIdForUpdate(secondId)
            .orElseThrow(() -> new ResponseStatusException(
                HttpStatus.NOT_FOUND, "Account not found: " + secondId
            ));

        BankAccount sender = fromId.equals(firstId) ? first : second;
        BankAccount receiver = toId.equals(firstId) ? first : second;

        if (sender.getBalance().compareTo(request.amount()) < 0) {
            throw new ResponseStatusException(
                HttpStatus.CONFLICT, "Insufficient funds"
            );
        }

        sender.withdraw(request.amount());
        afterDebit();
        receiver.deposit(request.amount());

        Transfer transfer = transferRepository.save(
            new Transfer(sender, receiver, request.amount())
        );

        return new TransferResponse(
            transfer.getId(),
            sender.getId(),
            receiver.getId(),
            transfer.getAmount(),
            transfer.getCreatedAt()
        );
    }
}