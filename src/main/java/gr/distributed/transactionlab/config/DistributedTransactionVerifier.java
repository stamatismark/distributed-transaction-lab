
package gr.distributed.transactionlab.config;

import org.springframework.boot.ApplicationRunner;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;
import org.springframework.transaction.PlatformTransactionManager;

@Configuration
@Profile("distributed")
public class DistributedTransactionVerifier {

    @Bean
    public ApplicationRunner verifyTransactionManager(
            PlatformTransactionManager transactionManager) {

        return args -> {
            System.out.println();
            System.out.println("==========================================");
            System.out.println("DISTRIBUTED TRANSACTION CONFIGURATION");
            System.out.println("==========================================");
            System.out.println("Transaction Manager: "
                    + transactionManager.getClass().getName());

            if (!(transactionManager instanceof
                    org.springframework.transaction.jta.JtaTransactionManager)) {

                throw new IllegalStateException(
                        "Expected JtaTransactionManager but found: "
                                + transactionManager.getClass().getName()
                );
            }

            System.out.println("JTA Transaction Manager: VERIFIED");
            System.out.println("==========================================");
            System.out.println();
        };
    }
}
