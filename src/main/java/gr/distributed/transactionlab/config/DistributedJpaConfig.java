
package gr.distributed.transactionlab.config;

import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.TransferRepository;

import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;
import org.springframework.context.annotation.ComponentScan.Filter;
import org.springframework.context.annotation.FilterType;
import org.springframework.data.jpa.repository.config.EnableJpaRepositories;
import org.springframework.orm.jpa.LocalContainerEntityManagerFactoryBean;
import org.springframework.orm.jpa.persistenceunit.PersistenceManagedTypes;
import org.springframework.orm.jpa.vendor.HibernateJpaVendorAdapter;

import javax.sql.DataSource;
import java.util.HashMap;
import java.util.Map;

@Configuration
@Profile("distributed")
@EnableJpaRepositories(
        basePackages = "gr.distributed.transactionlab.repository",
        entityManagerFactoryRef = "entityManagerFactory",
        transactionManagerRef = "transactionManager",
        excludeFilters = @Filter(
                type = FilterType.ASSIGNABLE_TYPE,
                classes = TransferRepository.class
        )
)
public class DistributedJpaConfig {

    @Bean(name = "entityManagerFactory")
    public LocalContainerEntityManagerFactoryBean entityManagerFactory(
            @Qualifier("accountsDataSource") DataSource accountsDataSource,
            @Value(
                    "${distributed.datasource.accounts.dialect:"
                            + "org.hibernate.dialect.PostgreSQLDialect}"
            ) String accountsDialect) {

        LocalContainerEntityManagerFactoryBean factory =
                new LocalContainerEntityManagerFactoryBean();

        // XA DataSource managed by Atomikos
        factory.setJtaDataSource(accountsDataSource);

        // Hibernate JPA provider
        HibernateJpaVendorAdapter vendorAdapter =
                new HibernateJpaVendorAdapter();

        vendorAdapter.setDatabasePlatform(accountsDialect);

        factory.setJpaVendorAdapter(vendorAdapter);

        // Explicit Hibernate configuration
        Map<String, Object> jpaProperties = new HashMap<>();

        jpaProperties.put("hibernate.dialect", accountsDialect);

        factory.setJpaPropertyMap(jpaProperties);

        // Entities stored in the accounts database
        factory.setManagedTypes(
                PersistenceManagedTypes.of(
                        User.class.getName(),
                        BankAccount.class.getName()
                )
        );

        factory.setPersistenceUnitName("accounts");

        return factory;
    }
}
