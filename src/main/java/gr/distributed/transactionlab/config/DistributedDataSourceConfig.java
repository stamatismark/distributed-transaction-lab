
package gr.distributed.transactionlab.config;

import com.atomikos.jdbc.AtomikosDataSourceBean;
import com.mysql.cj.jdbc.MysqlXADataSource;
import org.postgresql.xa.PGXADataSource;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Primary;
import org.springframework.context.annotation.Profile;

import javax.sql.DataSource;
import javax.sql.XADataSource;

@Configuration
@Profile("distributed")
public class DistributedDataSourceConfig {

    // Engine-agnostic XA datasource factory: the XA implementation
    // is selected from the JDBC url scheme, so the same bean
    // definitions support PostgreSQL-PostgreSQL, MySQL-MySQL and
    // heterogeneous MySQL-PostgreSQL deployments purely through
    // configuration (see the *-distributed-test profiles).
    private static XADataSource createXaDataSource(
            String url,
            String username,
            String password
    ) {

        if (url.startsWith("jdbc:mysql://")) {

            MysqlXADataSource xaDataSource = new MysqlXADataSource();
            xaDataSource.setUrl(url);
            xaDataSource.setUser(username);
            xaDataSource.setPassword(password);

            return xaDataSource;
        }

        PGXADataSource xaDataSource = new PGXADataSource();
        xaDataSource.setUrl(url);
        xaDataSource.setUser(username);
        xaDataSource.setPassword(password);

        return xaDataSource;
    }

    @Bean(name = "accountsDataSource", initMethod = "init", destroyMethod = "close")
    @Primary
    public DataSource accountsDataSource(
            @Value("${distributed.datasource.accounts.url}") String url,
            @Value("${distributed.datasource.accounts.username}") String username,
            @Value("${distributed.datasource.accounts.password}") String password,
            @Value("${benchmark.pool-size:20}") int poolSize,
            @Value("${distributed.datasource.borrow-timeout:30}") int borrowTimeout) {

        AtomikosDataSourceBean dataSource = new AtomikosDataSourceBean();
        dataSource.setUniqueResourceName("accountsXA");
        dataSource.setXaDataSource(createXaDataSource(url, username, password));
        dataSource.setMinPoolSize(Math.min(5, poolSize));
        dataSource.setMaxPoolSize(poolSize);
        dataSource.setBorrowConnectionTimeout(borrowTimeout);

        return dataSource;
    }

    @Bean(name = "transfersDataSource", initMethod = "init", destroyMethod = "close")
    public DataSource transfersDataSource(
            @Value("${distributed.datasource.transfers.url}") String url,
            @Value("${distributed.datasource.transfers.username}") String username,
            @Value("${distributed.datasource.transfers.password}") String password,
            @Value("${benchmark.pool-size:20}") int poolSize,
            @Value("${distributed.datasource.borrow-timeout:30}") int borrowTimeout) {

        AtomikosDataSourceBean dataSource = new AtomikosDataSourceBean();
        dataSource.setUniqueResourceName("transfersXA");
        dataSource.setXaDataSource(createXaDataSource(url, username, password));
        dataSource.setMinPoolSize(Math.min(5, poolSize));
        dataSource.setMaxPoolSize(poolSize);
        dataSource.setBorrowConnectionTimeout(borrowTimeout);

        return dataSource;
    }
}
