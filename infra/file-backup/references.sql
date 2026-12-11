BEGIN TRANSACTION READ ONLY;

-- Ready photos use two deterministic variants. A ready data export is a
-- single JSON object. Pending uploads and staging objects are transient.
SELECT key || '/photo' FROM file WHERE status = 'ready' AND purpose <> 'data_export'
UNION
SELECT key || '/preview' FROM file WHERE status = 'ready' AND purpose <> 'data_export'
UNION
SELECT key FROM file WHERE status = 'ready' AND purpose = 'data_export'
UNION
SELECT 'reference/' || upload.document_id || '/' || upload.id || '/source'
FROM reference_upload AS upload
JOIN reference_document AS document
  ON document.id = upload.document_id AND document.current_version = upload.version
WHERE NOT document.deleted;

COMMIT;
