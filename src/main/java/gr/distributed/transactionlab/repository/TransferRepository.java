package gr.distributed.transactionlab.repository;

import gr.distributed.transactionlab.entity.Transfer;
import org.springframework.data.jpa.repository.JpaRepository;

public interface TransferRepository extends JpaRepository<Transfer, Long> {
}