-- 每台数羊仪按场次标识存储计数及视频索引。视频本体只进入私有对象存储。
ALTER TABLE devices ADD COLUMN camera_sessions jsonb NOT NULL DEFAULT '{}'::jsonb,
    ADD CONSTRAINT camera_sessions_type CHECK (
        jsonb_typeof(camera_sessions) = 'object' AND
        (product_type = 'ai_camera' OR camera_sessions = '{}'::jsonb)
    );
