package gr.distributed.transactionlab.controller;

import gr.distributed.transactionlab.dto.CreateUserRequest;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.service.UserService;

import jakarta.validation.Valid;

import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/users")
public class UserController {

    private final UserService userService;

    public UserController(UserService userService) {
        this.userService = userService;
    }

    @PostMapping
    public ResponseEntity<User> createUser(
        @Valid @RequestBody CreateUserRequest request
    ) {
        User user = userService.createUser(request);

        return ResponseEntity
            .status(HttpStatus.CREATED)
            .body(user);
    }
}