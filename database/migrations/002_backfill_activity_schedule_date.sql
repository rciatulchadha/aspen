DO $$
DECLARE
    v_total integer;
    v_matched integer;
    v_unmatched integer;
    v_ambiguous integer;
    v_duplicates integer;
BEGIN
    CREATE TEMP TABLE activity_schedule_mapping
    ON COMMIT DROP
    AS
    WITH schedule_dates AS (
        SELECT d::date AS schedule_date
        FROM generate_series(
            CURRENT_DATE - 1,
            CURRENT_DATE + 7,
            INTERVAL '1 day'
        ) d
    ),
    environments AS (
        SELECT unnest(
            ARRAY['Maestro', 'V21', 'SDM']
        )::varchar AS environment
    ),
    generated AS (
        SELECT
            sd.schedule_date,
            f.environment,
            f.taskno,
            f.est_time
        FROM schedule_dates sd
        CROSS JOIN environments e
        CROSS JOIN LATERAL
            uf_autoeoxreplacedailylist(
                e.environment,
                sd.schedule_date::timestamp,
                EXTRACT(
                    ISODOW FROM sd.schedule_date
                )::integer::char(1)
            ) f
        WHERE f.taskno IS NOT NULL
          AND f.deleted = false
    )
    SELECT
        a.id AS activity_id,
        a.environment,
        a.taskno,
        MIN(g.schedule_date) AS schedule_date,
        COUNT(DISTINCT g.schedule_date) AS match_count
    FROM public.activities a
    LEFT JOIN generated g
        ON g.environment = a.environment
       AND g.taskno = a.taskno
       AND g.est_time = a.est_time
    WHERE a.deleted = false
      AND a.unplannedact = false
      AND a.environment IN (
          'Maestro', 'V21', 'SDM'
      )
    GROUP BY
        a.id,
        a.environment,
        a.taskno;

    SELECT COUNT(*)
    INTO v_total
    FROM activity_schedule_mapping;

    SELECT COUNT(*)
    INTO v_matched
    FROM activity_schedule_mapping
    WHERE match_count = 1;

    SELECT COUNT(*)
    INTO v_unmatched
    FROM activity_schedule_mapping
    WHERE match_count = 0;

    SELECT COUNT(*)
    INTO v_ambiguous
    FROM activity_schedule_mapping
    WHERE match_count > 1;

    IF v_unmatched > 0 OR v_ambiguous > 0 THEN
        RAISE EXCEPTION
            'Backfill validation failed: total %, matched %, unmatched %, ambiguous %',
            v_total,
            v_matched,
            v_unmatched,
            v_ambiguous;
    END IF;

    SELECT COUNT(*)
    INTO v_duplicates
    FROM (
        SELECT
            environment,
            taskno,
            schedule_date
        FROM activity_schedule_mapping
        GROUP BY
            environment,
            taskno,
            schedule_date
        HAVING COUNT(*) > 1
    ) duplicates;

    IF v_duplicates > 0 THEN
        RAISE EXCEPTION
            'Backfill validation failed: % duplicate logical identities',
            v_duplicates;
    END IF;
    IF EXISTS (
        SELECT 1
        FROM public.activities a
        JOIN activity_schedule_mapping m
          ON m.activity_id = a.id
        WHERE a.schedule_date IS NOT NULL
          AND a.schedule_date IS DISTINCT FROM m.schedule_date
    ) THEN
        RAISE EXCEPTION
           'Backfill validation failed: existing schedule_date conflicts with calculated operational date';
    END IF;
    UPDATE public.activities a
    SET schedule_date = m.schedule_date
    FROM activity_schedule_mapping m
    WHERE a.id = m.activity_id
      AND a.schedule_date IS NULL;

    RAISE NOTICE
        'Backfill completed: total %, matched %, unmatched %, ambiguous %, duplicate identities %',
        v_total,
        v_matched,
        v_unmatched,
        v_ambiguous,
        v_duplicates;
END;
$$;
