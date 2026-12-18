package platform

// 仅根据板端原始 JSON 数字判断。旧关联行只用于外键，不能单独证明有耳标。
const TaggedSQL = "(board_record->'source' IN ('0'::jsonb,'1'::jsonb))"
const TemporarySQL = "(board_record->'source' = '2'::jsonb)"
const VisibleSheepSQL = "EXISTS (SELECT 1 FROM wool_records w WHERE w.ranch_id=s.ranch_id AND w.sheep_id=s.id AND " + TaggedSQL + ")"
