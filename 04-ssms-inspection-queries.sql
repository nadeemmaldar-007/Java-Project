/* =====================================================================================================
   Acme MWO - handy read-only queries to look inside the database from SSMS 22. Run one block at a time.
   ===================================================================================================== */
USE MwoDb;
GO

-- 1. Who can sign in, with which roles (passwords are salted PBKDF2 hashes, never readable)
SELECT u.Username, u.DisplayName, u.Email, u.IsActive, u.FailedLoginCount, u.LockoutEnd, u.LastLoginAt,
       STRING_AGG(r.Role, ', ') AS Roles
FROM dbo.Users u LEFT JOIN dbo.UserRoles r ON r.UserId = u.Id
GROUP BY u.Username, u.DisplayName, u.Email, u.IsActive, u.FailedLoginCount, u.LockoutEnd, u.LastLoginAt
ORDER BY u.Username;

-- 2. All live work orders with who is involved (soft-deleted ones are left out here, shown in query 3)
SELECT w.Number, w.Title, w.Priority, w.Status, w.DueDate, w.Plant, w.Line, w.AssetTag,
       rq.DisplayName AS Requester, tc.DisplayName AS Technician, sp.DisplayName AS Supervisor, w.UpdatedAt
FROM dbo.WorkOrders w
JOIN dbo.Users rq ON rq.Id = w.RequesterId
LEFT JOIN dbo.Users tc ON tc.Id = w.TechnicianId
LEFT JOIN dbo.Users sp ON sp.Id = w.SupervisorId
WHERE w.IsDeleted = 0
ORDER BY w.Number;

-- 3. Soft-deleted work orders: still in the database, with who deleted them and why
SELECT w.Number, w.Title, w.Status, w.DeletedAt, d.DisplayName AS DeletedBy, w.DeleteReason
FROM dbo.WorkOrders w LEFT JOIN dbo.Users d ON d.Id = w.DeletedById
WHERE w.IsDeleted = 1
ORDER BY w.DeletedAt DESC;

-- 3b. Work orders a plant manager reassigned to a supervisor (escalation), live or deleted
SELECT w.Number, w.Title, w.Status, w.IsDeleted, w.EscalatedAt, pm.DisplayName AS EscalatedBy, sp.DisplayName AS CurrentSupervisor
FROM dbo.WorkOrders w
JOIN dbo.Users pm ON pm.Id = w.EscalatedById
LEFT JOIN dbo.Users sp ON sp.Id = w.SupervisorId
WHERE w.EscalatedAt IS NOT NULL
ORDER BY w.EscalatedAt DESC;

-- 3c. The audit trail of the "big" actions across all work orders: escalations, soft deletes and attachment removals
SELECT h.Timestamp, w.Number, h.UserName, h.ActorRole, h.Action, h.OldValue, h.NewValue, h.Comment
FROM dbo.WorkOrderHistory h JOIN dbo.WorkOrders w ON w.Id = h.WorkOrderId
WHERE h.Action IN (N'Escalated', N'SoftDeleted', N'AttachmentRemoved')
ORDER BY h.Timestamp DESC, h.Id DESC;

-- 4. Complete history of one work order (append-only: every change, who, when, from/to)
DECLARE @number nvarchar(20) = N'MWO-2026-0001';
SELECT h.Timestamp, h.UserName, h.ActorRole, h.Action, h.FromStatus, h.ToStatus, h.Field, h.OldValue, h.NewValue, h.Comment
FROM dbo.WorkOrderHistory h JOIN dbo.WorkOrders w ON w.Id = h.WorkOrderId
WHERE w.Number = @number
ORDER BY h.Timestamp, h.Id;

-- 5. Overdue work (what the plant manager dashboard counts): due before today and not Completed/Cancelled
SELECT w.Number, w.Title, w.Priority, w.Status, w.DueDate, DATEDIFF(day, w.DueDate, CAST(SYSDATETIMEOFFSET() AT TIME ZONE 'India Standard Time' AS date)) AS DaysOverdue
FROM dbo.WorkOrders w
WHERE w.IsDeleted = 0 AND w.Status NOT IN (N'Completed', N'Cancelled') AND w.DueDate < CAST(SYSDATETIMEOFFSET() AT TIME ZONE 'India Standard Time' AS date)
ORDER BY DaysOverdue DESC;

-- 6. Attachments (metadata only; the files themselves live on disk under App_Data/attachments, named by GUID)
SELECT w.Number, a.FileName, a.ContentType, a.SizeBytes, a.ScanStatus, a.UploadedAt, u.DisplayName AS UploadedBy,
       CASE WHEN a.DeletedAt IS NULL THEN 'active' ELSE 'removed (soft)' END AS State
FROM dbo.WorkOrderAttachments a
JOIN dbo.WorkOrders w ON w.Id = a.WorkOrderId
JOIN dbo.Users u ON u.Id = a.UploadedById
ORDER BY a.UploadedAt DESC;

-- 7. E-mail notifications: queued, sent or failing
SELECT o.CreatedAt, w.Number, o.EventType, o.RecipientRole, o.Recipient, o.Attempts, o.SentAt, o.NextAttemptAt, o.LastError
FROM dbo.NotificationOutbox o JOIN dbo.WorkOrders w ON w.Id = o.WorkOrderId
ORDER BY o.CreatedAt DESC;

-- 8. Work order number counters (next number = LastValue + 1)
SELECT [Year], LastValue FROM dbo.NumberCounters;

-- 9. Is the history protection in place? (expect one row)
SELECT name, is_instead_of_trigger FROM sys.triggers WHERE name = N'trg_WorkOrderHistory_AppendOnly';
