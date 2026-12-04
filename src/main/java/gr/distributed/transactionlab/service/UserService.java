package gr.distributed.transactionlab.service;

import gr.distributed.transactionlab.dto.CreateUserRequest;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.UserRepository;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import static org.springframework.http.HttpStatus.CONFLICT;

@Service
public class UserService {

    private final UserRepository userRepository;

    public UserService(UserRepository userRepository) {
        this.userRepository = userRepository;
    }

    @Transactional
    public User createUser(CreateUserRequest request) {

        if (userRepository.existsByEmail(request.email())) {
            throw new ResponseStatusException(
                CONFLICT,
                "Email already exists"
            );
        }

        User user = new User(
            request.name(),
            request.email()
        );

        return userRepository.save(user);
    }
}