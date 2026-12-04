
package gr.distributed.transactionlab.config;

import com.atomikos.jdbc.AtomikosDataSourceBean;
import org.postgresql.xa.PGXADataSource;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Primary;
import org.springframework.context.annotation.Profile;

import javax.sql.DataSource;

@Configuration
@Profile("distributed")
public class DistributedDataSourceConfig {

    @Bean(name = "accountsDataSource", initMethod = "init", destroyMethod = "close")
    @Primary
    public DataSource accountsDataSource(
            @Value("${distributed.datasource.accounts.url}") String url,
            @Value("${distributed.datasource.accounts.username}") String username,
            @Value("${distributed.datasource.accounts.password}") String password,
            @Value("${benchmark.pool-size:20}") int poolSize) {

        PGXADataSource xaDataSource = new PGXADataSource();
        xaDataSource.setUrl(url);
        xaDataSource.setUser(username);
        xaDataSource.setPassword(password);

        AtomikosDataSourceBean dataSource = new AtomikosDataSourceBean();
        dataSource.setUniqueResourceName("accountsXA");
        dataSource.setXaDataSource(xaDataSource);
        dataSource.setMinPoolSize(Math.min(5, poolSize));
        dataSource.setMaxPoolSize(poolSize);
        dataSource.setBorrowConnectionTimeout(30);

        return dataSource;
    }

    @Bean(name = "transfersDataSource", initMethod = "init", destroyMethod = "close")
    public DataSource transfersDataSource(
            @Value("${distributed.datasource.transfers.url}") String url,
            @Value("${distributed.datasource.transfers.username}") String username,
            @Value("${distributed.datasource.transfers.password}") String password,
            @Value("${benchmark.pool-size:20}") int poolSize) {

        PGXADataSource xaDataSource = new PGXADataSource();
        xaDataSource.setUrl(url);
        xaDataSource.setUser(username);
        xaDataSource.setPassword(password);

        AtomikosDataSourceBean dataSource = new AtomikosDataSourceBean();
        dataSource.setUniqueResourceName("transfersXA");
        dataSource.setXaDataSource(xaDataSource);
        dataSource.setMinPoolSize(Math.min(5, poolSize));
        dataSource.setMaxPoolSize(poolSize);
        dataSource.setBorrowConnectionTimeout(30);

        return dataSource;
    }
}
