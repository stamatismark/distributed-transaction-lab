package gr.distributed.transactionlab.controller;

import gr.distributed.transactionlab.dto.*;
import gr.distributed.transactionlab.service.TransferOperations;

import jakarta.validation.Valid;

import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/transfers")
public class TransferController {

    private final TransferOperations transferService;

    public TransferController(TransferOperations transferService) {
        this.transferService = transferService;
    }

    @PostMapping
    public ResponseEntity<TransferResponse> createTransfer(
            @Valid @RequestBody CreateTransferRequest request) {

        return ResponseEntity
            .status(HttpStatus.CREATED)
            .body(transferService.transfer(request));
    }
}