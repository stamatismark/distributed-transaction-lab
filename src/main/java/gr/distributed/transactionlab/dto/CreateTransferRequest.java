package gr.distributed.transactionlab.dto;

import jakarta.validation.constraints.*;
import java.math.BigDecimal;

public record CreateTransferRequest(
    @NotNull @Positive Long fromAccountId,
    @NotNull @Positive Long toAccountId,
    @NotNull @DecimalMin("0.01")
    @Digits(integer = 17, fraction = 2)
    BigDecimal amount
) {}