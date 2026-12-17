ALTER TABLE public.activities
ADD COLUMN IF NOT EXISTS schedule_date DATE;

CREATE INDEX IF NOT EXISTS
    idx_activities_schedule_identity
ON public.activities (
    environment,
    taskno,
    schedule_date
);
