/*
One-time migration: let dbo.PlanNote be kept in sync with the Access notes
(stg.Notes) by recording which legacy note each row came from.

1. Adds dbo.PlanNote.LegacyNotesID (the Access NotesID; NULL for notes created
   in the app).
2. Fills it for the existing rows, which were copied from dbo.Notes: each is
   matched to the one legacy note with the same jurisdiction and text.
3. Adds a unique index on LegacyNotesID (ignoring NULLs), so a legacy note can
   never be loaded twice.

Runs as a single transaction: if any existing row matches no legacy note or
more than one, nothing is changed. Safe to re-run.

Apply before deploying dbo.merge_PlanNote and the Shiny app version whose Notes
tab uses dbo.PlanNote.
*/
USE CompPlanReview;
GO

SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    IF COL_LENGTH('dbo.PlanNote', 'LegacyNotesID') IS NULL
        ALTER TABLE dbo.PlanNote ADD LegacyNotesID int NULL;

    -- Statements that reference the new column run through EXEC so they compile
    -- after it exists
    DECLARE @ambiguous int;
    EXEC sp_executesql N'
        SELECT @n = COUNT(*) FROM (
            SELECT pn.ID
            FROM dbo.PlanNote pn
            JOIN dbo.[Plan] p ON p.ID = pn.PlanID
            LEFT JOIN dbo.Notes n ON n.Jurisdiction = p.JurisdictionID
                                 AND CAST(n.Notes AS nvarchar(2000)) = pn.Note
            WHERE pn.LegacyNotesID IS NULL
            GROUP BY pn.ID
            HAVING COUNT(n.NotesID) <> 1
        ) x',
        N'@n int OUTPUT', @n = @ambiguous OUTPUT;
    IF @ambiguous > 0
    BEGIN
        DECLARE @msg nvarchar(200) = CONCAT(@ambiguous, N' PlanNote row(s) match no legacy note or more than one. Nothing was changed.');
        THROW 50000, @msg, 1;
    END

    EXEC(N'UPDATE pn SET LegacyNotesID = n.NotesID
           FROM dbo.PlanNote pn
           JOIN dbo.[Plan] p ON p.ID = pn.PlanID
           JOIN dbo.Notes n ON n.Jurisdiction = p.JurisdictionID
                           AND CAST(n.Notes AS nvarchar(2000)) = pn.Note
           WHERE pn.LegacyNotesID IS NULL');

    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.PlanNote') AND name = 'UX_PlanNote_LegacyNotesID')
        EXEC(N'CREATE UNIQUE NONCLUSTERED INDEX UX_PlanNote_LegacyNotesID ON dbo.PlanNote (LegacyNotesID) WHERE LegacyNotesID IS NOT NULL');

    COMMIT TRANSACTION;
    PRINT 'dbo.PlanNote migration complete.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
