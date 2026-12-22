/*
One-time migration: link dbo.Actions to dbo.[Plan], and move the numbering of
actions created in the app above the legacy (Access) ID range.

1. Adds dbo.Actions.PlanID.
2. Assigns every existing action to its jurisdiction's 2024 plan (all existing
   data belongs to the 2024 plans).
3. Makes PlanID required and adds FK_Actions_Plan.
4. Reseeds the identity so new app-created actions start at 100000.
   merge_Actions refuses staging IDs in that range, so the two never collide.

Runs as a single transaction: if any action can't be matched to a 2024 plan,
nothing is changed. Safe to re-run.

Apply before deploying the Shiny app version that filters Actions by plan, and
deploy the updated dbo.merge_Actions (which now takes @PlanYear) alongside it.
*/
USE CompPlanReview;
GO

SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    IF COL_LENGTH('dbo.Actions', 'PlanID') IS NULL
        ALTER TABLE dbo.Actions ADD PlanID int NULL;

    -- Statements that reference the new column run through EXEC so they compile
    -- after it exists
    EXEC(N'UPDATE a SET PlanID = p.ID
           FROM dbo.Actions a
           JOIN dbo.[Plan] p ON p.JurisdictionID = a.Jurisdiction AND p.[Year] = 2024
           WHERE a.PlanID IS NULL');

    DECLARE @unlinked int;
    EXEC sp_executesql N'SELECT @n = COUNT(*) FROM dbo.Actions WHERE PlanID IS NULL',
                       N'@n int OUTPUT', @n = @unlinked OUTPUT;
    IF @unlinked > 0
    BEGIN
        DECLARE @msg nvarchar(200) = CONCAT(@unlinked, N' action(s) have no 2024 plan for their jurisdiction. Nothing was changed.');
        THROW 50000, @msg, 1;
    END

    EXEC(N'ALTER TABLE dbo.Actions ALTER COLUMN PlanID int NOT NULL');

    IF OBJECT_ID('dbo.FK_Actions_Plan', 'F') IS NULL
        EXEC(N'ALTER TABLE dbo.Actions ADD CONSTRAINT FK_Actions_Plan FOREIGN KEY (PlanID) REFERENCES dbo.[Plan] (ID)');

    -- Next app-created action gets ID 100000
    IF IDENT_CURRENT('dbo.Actions') < 99999
        DBCC CHECKIDENT ('dbo.Actions', RESEED, 99999);

    COMMIT TRANSACTION;
    PRINT 'dbo.Actions migration complete.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
