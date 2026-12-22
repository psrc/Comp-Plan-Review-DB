SET QUOTED_IDENTIFIER ON
GO
SET ANSI_NULLS ON
GO
CREATE PROCEDURE [dbo].[merge_Actions] @PlanYear smallint
AS
/*
Upserts stg.Actions into dbo.Actions, keeping the legacy ActionsID as dbo.Actions.ID.

@PlanYear: the plan year (dbo.[Plan].[Year]) that NEW actions are assigned to.
Existing actions keep the year of the plan they are already on; if staging changes
an action's jurisdiction, it moves to the new jurisdiction's plan for that same year.

IDs of 100000 and up are reserved for actions created in the app, so the merge
refuses to run if staging contains any.
*/
BEGIN
    SET NOCOUNT ON;

    -- Step 1: Validate staging before changing anything
    IF EXISTS (SELECT 1 FROM [stg].[Actions] WHERE [ActionsID] >= 100000)
        THROW 50001, 'stg.Actions has ActionsID values of 100000 or more, which are reserved for actions created in the app. Nothing was merged.', 1;

    SELECT s.[ActionsID], s.[Jurisdiction], s.[ActionsDate], s.[Actions], s.[ActionsFile],
           tp.[ID] AS [PlanID]
    INTO #source
    FROM [stg].[Actions] AS s
    LEFT JOIN [dbo].[Actions] AS a  ON a.[ID] = s.[ActionsID]
    LEFT JOIN [dbo].[Plan]    AS cp ON cp.[ID] = a.[PlanID]
    LEFT JOIN [dbo].[Plan]    AS tp ON tp.[JurisdictionID] = s.[Jurisdiction]
                                   AND tp.[Year] = COALESCE(cp.[Year], @PlanYear);

    IF EXISTS (SELECT 1 FROM #source WHERE [PlanID] IS NULL)
    BEGIN
        DECLARE @msg nvarchar(400) = CONCAT(
            (SELECT COUNT(*) FROM #source WHERE [PlanID] IS NULL),
            N' row(s) in stg.Actions have no matching plan in dbo.[Plan] (new rows need a plan for their jurisdiction in @PlanYear = ',
            @PlanYear, N'). Nothing was merged.');
        THROW 50002, @msg, 1;
    END

    -- Step 2: Enable IDENTITY_INSERT to allow explicit ID values from staging
    SET IDENTITY_INSERT [dbo].[Actions] ON;

    -- Step 3: MERGE statement to upsert data from staging to destination
    MERGE [dbo].[Actions] AS target
    USING #source AS source
    ON target.[ID] = source.[ActionsID]

    WHEN MATCHED THEN
        UPDATE SET
            target.[Jurisdiction] = source.[Jurisdiction],
            target.[ActionsDate] = source.[ActionsDate],
            target.[Actions] = source.[Actions],
            target.[ActionsFile] = source.[ActionsFile],
            target.[PlanID] = source.[PlanID]

    WHEN NOT MATCHED BY TARGET THEN
        INSERT ([ID], [Jurisdiction], [ActionsDate], [Actions], [ActionsFile], [PlanID])
        VALUES (source.[ActionsID], source.[Jurisdiction], source.[ActionsDate], source.[Actions], source.[ActionsFile], source.[PlanID])
    ;

    -- Step 4: Disable IDENTITY_INSERT
    SET IDENTITY_INSERT [dbo].[Actions] OFF;

END
GO
