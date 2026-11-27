-- Proje toplama hızı: son 5 dakikayı 1'er dakikalık dilimlere böler.
-- Yalnızca tamamlanan liste görevleri ve detayı biten işletmeler sayılır.
-- Dönen diziler eskiden yeniye: [4 dk önce … son 1 dk].

CREATE INDEX IF NOT EXISTS idx_scan_tasks_list_completed_at
  ON public.scan_tasks (completed_at)
  WHERE status = 'completed' AND task_type = 'list';

CREATE INDEX IF NOT EXISTS idx_businesses_detailed_at
  ON public.businesses (detailed_at)
  WHERE detail_status = 'completed' AND detailed_at IS NOT NULL;

CREATE OR REPLACE FUNCTION public.get_project_collect_rate(p_project_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_now timestamptz := now();
  v_list integer[] := ARRAY[0, 0, 0, 0, 0];
  v_detail integer[] := ARRAY[0, 0, 0, 0, 0];
  v_age integer;
  v_count integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated';
  END IF;

  FOR v_age, v_count IN
    SELECT
      floor(extract(epoch FROM (v_now - t.completed_at)) / 60)::integer,
      count(*)::integer
    FROM public.scan_tasks t
    JOIN public.scan_jobs j ON j.id = t.scan_job_id
    WHERE j.project_id = p_project_id
      AND t.task_type = 'list'
      AND t.status = 'completed'
      AND t.completed_at IS NOT NULL
      AND t.completed_at > v_now - interval '5 minutes'
      AND t.completed_at <= v_now
    GROUP BY 1
  LOOP
    IF v_age BETWEEN 0 AND 4 THEN
      v_list[5 - v_age] := v_count;
    END IF;
  END LOOP;

  FOR v_age, v_count IN
    SELECT
      floor(extract(epoch FROM (v_now - b.detailed_at)) / 60)::integer,
      count(*)::integer
    FROM public.businesses b
    WHERE b.detail_status = 'completed'
      AND b.detailed_at IS NOT NULL
      AND b.detailed_at > v_now - interval '5 minutes'
      AND b.detailed_at <= v_now
      AND EXISTS (
        SELECT 1
        FROM public.scan_results sr
        JOIN public.scan_jobs j ON j.id = sr.scan_job_id
        WHERE sr.business_id = b.id
          AND j.project_id = p_project_id
      )
    GROUP BY 1
  LOOP
    IF v_age BETWEEN 0 AND 4 THEN
      v_detail[5 - v_age] := v_count;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'list_buckets', to_jsonb(v_list),
    'detail_buckets', to_jsonb(v_detail)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_project_collect_rate(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_project_collect_rate(uuid) TO authenticated, service_role;
