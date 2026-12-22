/*
One-time migration: link dbo.Correspondence to dbo.[Plan], and move the numbering
of correspondence created in the app above the legacy (Access) ID range.

1. Adds dbo.Correspondence.PlanID.
2. Assigns all existing correspondence to its jurisdiction's 2024 plan (all
   existing data belongs to the 2024 plans).
3. Makes PlanID required and adds FK_Correspondence_Plan.
4. Reseeds the identity so new app-created correspondence starts at 100000.
   merge_Correspondence refuses staging IDs in that range, so the two never collide.

Runs as a single transaction: if any correspondence can't be matched to a 2024
plan, nothing is changed. Safe to re-run.

Apply before deploying the Shiny app version that filters Correspondence by plan,
and deploy the updated dbo.merge_Correspondence (which now takes @PlanYear)
alongside it.
*/
USE CompPlanReview;
GO

SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    IF COL_LENGTH('dbo.Correspondence', 'PlanID') IS NULL
        ALTER TABLE dbo.Correspondence ADD PlanID int NULL;

    -- Statements that reference the new column run through EXEC so they compile
    -- after it exists
    EXEC(N'UPDATE c SET PlanID = p.ID
           FROM dbo.Correspondence c
           JOIN dbo.[Plan] p ON p.JurisdictionID = c.Jurisdiction AND p.[Year] = 2024
           WHERE c.PlanID IS NULL');

    DECLARE @unlinked int;
    EXEC sp_executesql N'SELECT @n = COUNT(*) FROM dbo.Correspondence WHERE PlanID IS NULL',
                       N'@n int OUTPUT', @n = @unlinked OUTPUT;
    IF @unlinked > 0
    BEGIN
        DECLARE @msg nvarchar(200) = CONCAT(@unlinked, N' correspondence row(s) have no 2024 plan for their jurisdiction. Nothing was changed.');
        THROW 50000, @msg, 1;
    END

    EXEC(N'ALTER TABLE dbo.Correspondence ALTER COLUMN PlanID int NOT NULL');

    IF OBJECT_ID('dbo.FK_Correspondence_Plan', 'F') IS NULL
        EXEC(N'ALTER TABLE dbo.Correspondence ADD CONSTRAINT FK_Correspondence_Plan FOREIGN KEY (PlanID) REFERENCES dbo.[Plan] (ID)');

    -- Next app-created correspondence gets ID 100000
    IF IDENT_CURRENT('dbo.Correspondence') < 99999
        DBCC CHECKIDENT ('dbo.Correspondence', RESEED, 99999);

    COMMIT TRANSACTION;
    PRINT 'dbo.Correspondence migration complete.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
