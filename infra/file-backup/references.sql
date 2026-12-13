BEGIN TRANSACTION READ ONLY;

-- Ready photos use two deterministic variants. A ready data export is a
-- single JSON object; linked ready voices use a single raw PCM object.
-- Pending uploads and unlinked voice drafts are transient.
SELECT key || '/photo' FROM file WHERE status = 'ready' AND purpose NOT IN ('data_export', 'chat_voice')
UNION
SELECT key || '/preview' FROM file WHERE status = 'ready' AND purpose NOT IN ('data_export', 'chat_voice')
UNION
SELECT key FROM file WHERE status = 'ready' AND purpose = 'data_export'
UNION
SELECT key FROM file WHERE status = 'ready' AND purpose = 'chat_voice' AND message_id IS NOT NULL
UNION
SELECT 'reference/' || upload.document_id || '/' || upload.id || '/source'
FROM reference_upload AS upload
JOIN reference_document AS document
  ON document.id = upload.document_id AND document.current_version = upload.version
WHERE NOT document.deleted;

COMMIT;
