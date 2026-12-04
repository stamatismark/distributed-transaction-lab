# Distributed Transaction Lab — Useful Commands

## 1. PostgreSQL Password

Εκτέλεσε την παρακάτω εντολή κάθε φορά που ανοίγεις νέο PowerShell terminal στο VS Code:

```powershell
$env:DB_PASSWORD = Read-Host "Enter PostgreSQL password"
```

## 2. Run Single-Database Application

```powershell
.\mvnw.cmd spring-boot:run
```

## 3. Run Distributed Application (Atomikos 2PC)

```powershell
.\mvnw.cmd spring-boot:run "-Pdistributed" "-Dspring-boot.run.profiles=distributed" "-Dspring-boot.run.arguments=--server.port=8081"
```

## 4. Run All Tests (single + distributed)

```powershell
.\mvnw.cmd clean test "-Pdistributed"
```

**Note:** Με την τρέχουσα ρύθμιση, αυτή η εντολή εκτελεί όλα τα tests που ανακαλύπτει το Maven, συμπεριλαμβανομένων των distributed tests.

## 5. Run Single-Database Tests Only

```powershell
.\mvnw.cmd test "-Dtest=TransferServiceIntegrationTest,TransferRollbackIntegrationTest,TransferConcurrencyIntegrationTest,TransferPerformanceTest"
```

## 6. Run Distributed Integration Tests

```powershell
.\mvnw.cmd test "-Pdistributed" "-Dtest=DistributedTransferIntegrationTest"
```

## Notes

- Το PostgreSQL πρέπει να είναι ενεργό.
- Η μεταβλητή `DB_PASSWORD` πρέπει να έχει οριστεί στο terminal πριν από την εκτέλεση.
- Για να σταματήσεις την εφαρμογή, πάτησε `Ctrl + C`.
- Μην αποθηκεύεις τον πραγματικό κωδικό της βάσης στο GitHub ή σε αρχεία του project.
