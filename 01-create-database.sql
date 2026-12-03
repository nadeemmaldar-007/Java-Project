/* =====================================================================================================
   Acme MWO - step 1 of 2: create an empty database.   Run in SQL Server Management Studio (SSMS 22).

   The TABLES are created by Entity Framework Core migrations (`dotnet ef database update`, or
   `dotnet run --project src/Mwo.Api -- migrate`), never by hand, so the database always matches the code.
   This script only makes the empty container and is safe to run more than once.
   ===================================================================================================== */
USE master;
GO

IF DB_ID(N'MwoDb') IS NULL
BEGIN
    CREATE DATABASE MwoDb COLLATE Latin1_General_100_CI_AS_SC_UTF8;   -- case-insensitive, accent-sensitive, UTF-8 capable
    PRINT 'Database MwoDb created.';
END
ELSE
    PRINT 'Database MwoDb already exists - nothing to do.';
GO

-- Read committed snapshot: readers never block writers (dashboards stay fast while work orders are being edited).
ALTER DATABASE MwoDb SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
GO
