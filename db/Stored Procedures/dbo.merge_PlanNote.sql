SET QUOTED_IDENTIFIER ON
GO
SET ANSI_NULLS ON
GO
CREATE PROCEDURE [dbo].[merge_PlanNote] @PlanYear smallint
AS
/*
Upserts the Access notes in stg.Notes into dbo.PlanNote, matching on
dbo.PlanNote.LegacyNotesID = stg.Notes.NotesID. Notes created in the app
(LegacyNotesID NULL) are never touched. dbo.PlanNote assigns its own IDs, so
there is no IDENTITY_INSERT and no ID range to reserve.

@PlanYear: the plan year (dbo.[Plan].[Year]) that NEW notes are assigned to.
Existing notes keep the year of the plan they are already on; if staging changes
a note's jurisdiction, it moves to the new jurisdiction's plan for that same year.

Mapping: Notes -> Note, NotesDate -> EntryDate, NotesStaff -> ReviewerID, with a
blank NotesStaff becoming the 'n/a' staff member. Staging rows with no note text
are skipped, since PlanNote.Note is required.

Replaces dbo.merge_Notes, which loads dbo.Notes (no longer used by the app).
*/
BEGIN
    SET NOCOUNT ON;

    DECLARE @NoStaffID int = (SELECT [ID] FROM [dbo].[Staff] WHERE [Staff] = 'n/a');

    -- Step 1: Validate staging before changing anything
    IF EXISTS (SELECT 1 FROM [stg].[Notes] WHERE [NotesID] IS NULL AND NULLIF(LTRIM([Notes]), '') IS NOT NULL)
        THROW 50001, 'stg.Notes has notes with no NotesID, so they cannot be matched on later loads. Nothing was merged.', 1;

    IF @NoStaffID IS NULL AND EXISTS (SELECT 1 FROM [stg].[Notes] WHERE [NotesStaff] IS NULL AND NULLIF(LTRIM([Notes]), '') IS NOT NULL)
        THROW 50003, 'dbo.Staff has no ''n/a'' row to use for notes with no staff. Nothing was merged.', 1;

    SELECT s.[NotesID],
           CAST(s.[Notes] AS nvarchar(2000)) AS [Note],
           s.[NotesDate] AS [EntryDate],
           COALESCE(st.[ID], CASE WHEN s.[NotesStaff] IS NULL THEN @NoStaffID END) AS [ReviewerID],
           s.[NotesStaff],
           tp.[ID] AS [PlanID]
    INTO #source
    FROM [stg].[Notes] AS s
    LEFT JOIN [dbo].[PlanNote] AS pn ON pn.[LegacyNotesID] = s.[NotesID]
    LEFT JOIN [dbo].[Plan]     AS cp ON cp.[ID] = pn.[PlanID]
    LEFT JOIN [dbo].[Plan]     AS tp ON tp.[JurisdictionID] = s.[Jurisdiction]
                                    AND tp.[Year] = COALESCE(cp.[Year], @PlanYear)
    LEFT JOIN [dbo].[Staff]    AS st ON st.[ID] = TRY_CAST(s.[NotesStaff] AS int)
    WHERE NULLIF(LTRIM(s.[Notes]), '') IS NOT NULL;

    IF EXISTS (SELECT 1 FROM #source WHERE [ReviewerID] IS NULL)
    BEGIN
        DECLARE @staffmsg nvarchar(400) = CONCAT(
            (SELECT COUNT(*) FROM #source WHERE [ReviewerID] IS NULL),
            N' row(s) in stg.Notes have a NotesStaff that is not a dbo.Staff ID. Nothing was merged.');
        THROW 50004, @staffmsg, 1;
    END

    IF EXISTS (SELECT 1 FROM #source WHERE [PlanID] IS NULL)
    BEGIN
        DECLARE @planmsg nvarchar(400) = CONCAT(
            (SELECT COUNT(*) FROM #source WHERE [PlanID] IS NULL),
            N' row(s) in stg.Notes have no matching plan in dbo.[Plan] (new rows need a plan for their jurisdiction in @PlanYear = ',
            @PlanYear, N'). Nothing was merged.');
        THROW 50002, @planmsg, 1;
    END

    -- Step 2: MERGE statement to upsert data from staging to destination
    MERGE [dbo].[PlanNote] AS target
    USING #source AS source
    ON target.[LegacyNotesID] = source.[NotesID]

    WHEN MATCHED THEN
        UPDATE SET
            target.[Note] = source.[Note],
            target.[EntryDate] = source.[EntryDate],
            target.[ReviewerID] = source.[ReviewerID],
            target.[PlanID] = source.[PlanID]

    WHEN NOT MATCHED BY TARGET THEN
        INSERT ([PlanID], [ReviewerID], [Note], [EntryDate], [LegacyNotesID])
        VALUES (source.[PlanID], source.[ReviewerID], source.[Note], source.[EntryDate], source.[NotesID])
    ;

END
GO
