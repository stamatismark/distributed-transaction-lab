package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.AccountResponse;
import gr.distributed.transactionlab.dto.CreateAccountRequest;
import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.BankAccountRepository;
import gr.distributed.transactionlab.repository.UserRepository;

import java.math.BigDecimal;

import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
public class BankAccountService {

    private final BankAccountRepository accountRepository;
    private final UserRepository userRepository;

    public BankAccountService(
            BankAccountRepository accountRepository,
            UserRepository userRepository) {

        this.accountRepository = accountRepository;
        this.userRepository = userRepository;
    }

    @Transactional
    public AccountResponse createAccount(CreateAccountRequest request) {

        User user = userRepository.findById(request.userId())
            .orElseThrow(() -> new ResponseStatusException(
                HttpStatus.NOT_FOUND,
                "User not found"
            ));

        BankAccount account = new BankAccount(
            user,
            new BigDecimal("0.00")
        );

        BankAccount saved = accountRepository.save(account);

        return toResponse(saved);
    }

    @Transactional(readOnly = true)
    public AccountResponse getAccount(Long id) {

        BankAccount account = accountRepository.findById(id)
            .orElseThrow(() -> new ResponseStatusException(
                HttpStatus.NOT_FOUND,
                "Account not found"
            ));

        return toResponse(account);
    }

    private AccountResponse toResponse(BankAccount account) {
        return new AccountResponse(
            account.getId(),
            account.getUser().getId(),
            account.getBalance()
        );
    }
}