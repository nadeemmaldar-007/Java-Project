/* =====================================================================================================
   Acme MWO - the work order history can only be ADDED to (requirement: "all the history of work orders is saved").

   `dotnet run --project src/Mwo.Api -- migrate` already creates this trigger. Use this script only if you applied the
   migration with `dotnet ef database update` instead. Safe to run more than once. Run AFTER the tables exist.
   ===================================================================================================== */
USE MwoDb;
GO
IF OBJECT_ID(N'dbo.trg_WorkOrderHistory_AppendOnly', N'TR') IS NULL
    EXEC(N'CREATE TRIGGER dbo.trg_WorkOrderHistory_AppendOnly ON dbo.WorkOrderHistory INSTEAD OF UPDATE, DELETE AS
           BEGIN SET NOCOUNT ON; THROW 51000, N''WorkOrderHistory is append-only: rows cannot be updated or deleted.'', 1; END');
GO
-- Proof (should fail with error 51000):
--   UPDATE dbo.WorkOrderHistory SET Comment = N'tamper' WHERE Id = (SELECT MIN(Id) FROM dbo.WorkOrderHistory);
