
package gr.distributed.transactionlab.config;

import gr.distributed.transactionlab.entity.BankAccount;
import gr.distributed.transactionlab.entity.User;
import gr.distributed.transactionlab.repository.TransferRepository;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.hibernate.autoconfigure.HibernatePropertiesCustomizer;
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
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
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

    // spring.jpa.properties.* are delivered as HibernatePropertiesCustomizer
    // beans; apply them here so settings like
    // hibernate.connection.handling_mode reach this manually built
    // EntityManagerFactory (needed for MySQL XA: hold one connection
    // per transaction instead of suspend/resume per statement).
    @Autowired(required = false)
    private List<HibernatePropertiesCustomizer> hibernatePropertiesCustomizers =
            new ArrayList<>();

    @Bean(name = "entityManagerFactory")
    public LocalContainerEntityManagerFactoryBean entityManagerFactory(
            @Qualifier("accountsDataSource") DataSource accountsDataSource,
            @Value("${distributed.datasource.accounts.url}") String accountsUrl,
            @Value("${distributed.datasource.accounts.dialect:"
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

        for (HibernatePropertiesCustomizer customizer : hibernatePropertiesCustomizers) {
            customizer.customize(jpaProperties);
        }

        jpaProperties.put("hibernate.dialect", accountsDialect);

        // MySQL Connector/J cannot resume suspended XA branches
        // (XAER_INVAL on resume), so for MySQL accounts hold ONE
        // physical connection per transaction instead of releasing
        // it after each statement (which triggers suspend/resume
        // under Atomikos pooling). PostgreSQL drivers handle
        // resume fine, so PostgreSQL keeps its historical
        // connection handling.
        if (accountsUrl.startsWith("jdbc:mysql://")) {
            jpaProperties.put("hibernate.connection.handling_mode",
                    "DELAYED_ACQUISITION_AND_RELEASE_AFTER_TRANSACTION");
        }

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
