-- 来源缺失的历史检测保留原始数据并进入待核查，不影响新记录来源校验。
CREATE OR REPLACE FUNCTION ranch_board_histograms_valid(payload jsonb, expected_record_id uuid, expected_batch_id bigint, expected_animal_id text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
DECLARE
    points numeric;
    histogram record;
    bins jsonb;
    bin_value jsonb;
    total numeric;
    width numeric;
BEGIN
    IF jsonb_typeof(payload) <> 'object'
        OR NOT payload ?& ARRAY['record_id', 'batch_id', 'animal_id', 'time', 'measured_at', 'mode', 'unit', 'stats', 'distribution', 'complete', 'requested', 'captured', 'analyzed', 'light', 'comparison_id', 'comparison_round', 'retest_group', 'retest_number']
        OR payload ->> 'record_id' <> expected_record_id::text
        OR jsonb_typeof(payload -> 'batch_id') <> 'number' OR (payload ->> 'batch_id')::numeric <> expected_batch_id
        OR payload ->> 'animal_id' <> expected_animal_id
        OR payload ->> 'complete' <> 'true' OR payload ->> 'unit' <> 'μm'
        OR payload ->> 'mode' NOT IN ('0', '1', '2')
        OR (payload ? 'source' AND (jsonb_typeof(payload -> 'source') <> 'number' OR payload ->> 'source' NOT IN ('0', '1', '2')))
        OR jsonb_typeof(payload #> '{stats,points}') <> 'number' THEN
        RETURN false;
    END IF;
    points := (payload #>> '{stats,points}')::numeric;
    IF points <> trunc(points) OR points NOT BETWEEN 0 AND 4294967295 THEN RETURN false; END IF;

    FOR histogram IN
        SELECT ARRAY['stats', 'bins']::text[] AS path, 31 AS bin_count
        UNION ALL
        SELECT ARRAY['distribution', 'bins']::text[], 256
    LOOP
        bins := payload #> histogram.path;
        IF jsonb_typeof(bins) <> 'array' OR jsonb_array_length(bins) <> histogram.bin_count THEN RETURN false; END IF;
        total := 0;
        FOR bin_value IN SELECT elements.value FROM jsonb_array_elements(bins) AS elements(value) LOOP
            IF jsonb_typeof(bin_value) <> 'number' THEN RETURN false; END IF;
            total := total + bin_value::text::numeric;
            IF total > 4294967295 THEN RETURN false; END IF;
        END LOOP;
        IF total <> points THEN RETURN false; END IF;
    END LOOP;

    IF jsonb_typeof(payload #> '{distribution,bin_width_um}') <> 'number' THEN RETURN false; END IF;
    width := (payload #>> '{distribution,bin_width_um}')::numeric;
    IF width < 1 THEN RETURN false; END IF;
    WHILE width >= 2 AND mod(width, 2) = 0 LOOP width := width / 2; END LOOP;
    RETURN width = 1;
END;
$$;
