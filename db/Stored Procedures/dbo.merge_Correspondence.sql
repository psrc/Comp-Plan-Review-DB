SET QUOTED_IDENTIFIER ON
GO
SET ANSI_NULLS ON
GO
CREATE PROCEDURE [dbo].[merge_Correspondence] @PlanYear smallint
AS
/*
Upserts stg.Correspondence into dbo.Correspondence, keeping the legacy
CorrespondenceID as dbo.Correspondence.ID.

@PlanYear: the plan year (dbo.[Plan].[Year]) that NEW correspondence is assigned to.
Existing correspondence keeps the year of the plan it is already on; if staging
changes its jurisdiction, it moves to the new jurisdiction's plan for that same year.

IDs of 100000 and up are reserved for correspondence created in the app, so the
merge refuses to run if staging contains any.
*/
BEGIN
    SET NOCOUNT ON;

    -- Step 1: Validate staging before changing anything
    IF EXISTS (SELECT 1 FROM [stg].[Correspondence] WHERE [CorrespondenceID] >= 100000)
        THROW 50001, 'stg.Correspondence has CorrespondenceID values of 100000 or more, which are reserved for correspondence created in the app. Nothing was merged.', 1;

    SELECT s.[CorrespondenceID], s.[CorrespondenceDate], s.[CorrespondenceDescription],
           s.[CorrespondenceFile], s.[Jurisdiction],
           tp.[ID] AS [PlanID]
    INTO #source
    FROM [stg].[Correspondence] AS s
    LEFT JOIN [dbo].[Correspondence] AS c  ON c.[ID] = s.[CorrespondenceID]
    LEFT JOIN [dbo].[Plan]           AS cp ON cp.[ID] = c.[PlanID]
    LEFT JOIN [dbo].[Plan]           AS tp ON tp.[JurisdictionID] = s.[Jurisdiction]
                                          AND tp.[Year] = COALESCE(cp.[Year], @PlanYear);

    IF EXISTS (SELECT 1 FROM #source WHERE [PlanID] IS NULL)
    BEGIN
        DECLARE @msg nvarchar(400) = CONCAT(
            (SELECT COUNT(*) FROM #source WHERE [PlanID] IS NULL),
            N' row(s) in stg.Correspondence have no matching plan in dbo.[Plan] (new rows need a plan for their jurisdiction in @PlanYear = ',
            @PlanYear, N'). Nothing was merged.');
        THROW 50002, @msg, 1;
    END

    -- Step 2: Enable IDENTITY_INSERT to allow explicit ID values from staging
    SET IDENTITY_INSERT [dbo].[Correspondence] ON;

    -- Step 3: MERGE statement to upsert data from staging to destination
    MERGE [dbo].[Correspondence] AS target
    USING #source AS source
    ON target.[ID] = source.[CorrespondenceID]

    WHEN MATCHED THEN
        UPDATE SET
            target.[CorrespondenceDate] = source.[CorrespondenceDate],
            target.[CorrespondenceDescription] = source.[CorrespondenceDescription],
            target.[CorrespondenceFile] = source.[CorrespondenceFile],
            target.[Jurisdiction] = source.[Jurisdiction],
            target.[PlanID] = source.[PlanID]

    WHEN NOT MATCHED BY TARGET THEN
        INSERT ([ID], [CorrespondenceDate], [CorrespondenceDescription], [CorrespondenceFile], [Jurisdiction], [PlanID])
        VALUES (source.[CorrespondenceID], source.[CorrespondenceDate], source.[CorrespondenceDescription], source.[CorrespondenceFile], source.[Jurisdiction], source.[PlanID])
    ;

    -- Step 4: Disable IDENTITY_INSERT
    SET IDENTITY_INSERT [dbo].[Correspondence] OFF;

END
GO
