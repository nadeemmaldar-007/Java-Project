/* =====================================================================================================
   Acme MWO - OPTIONAL: a least-privilege SQL login for the running web app (recommended outside your laptop).

   The app needs to read, insert and update, and NEVER to delete: deletes are soft (IsDeleted flag) and the history is
   append-only. Denying DELETE at the database turns that rule from "the code behaves" into "the database refuses".
   Run the migrations with a different, more powerful login (for example your own Windows login).

   Replace the password, run in SSMS, then use this connection string for the app (keep it in user-secrets or an
   environment variable, never in a file you commit):
       Server=localhost;Database=MwoDb;User Id=mwo_app;Password=<the password>;TrustServerCertificate=True;Encrypt=True
   ===================================================================================================== */
USE master;
GO
IF SUSER_ID(N'mwo_app') IS NULL
    CREATE LOGIN mwo_app WITH PASSWORD = N'CHANGE-ME-to-a-long-random-password!1', CHECK_POLICY = ON;
GO
USE MwoDb;
GO
IF USER_ID(N'mwo_app') IS NULL
    CREATE USER mwo_app FOR LOGIN mwo_app;
GO
ALTER ROLE db_datareader ADD MEMBER mwo_app;
ALTER ROLE db_datawriter ADD MEMBER mwo_app;
DENY DELETE ON SCHEMA::dbo TO mwo_app;          -- soft delete only
DENY ALTER  ON SCHEMA::dbo TO mwo_app;          -- no schema changes from the web app
GO
-- Note: when the app runs `migrate` itself it needs schema rights. Run migrations as a different login and keep this one for the web app.
