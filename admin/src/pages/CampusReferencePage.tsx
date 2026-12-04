import {
  Button,
  Dialog,
  DialogActions,
  DialogTitle,
  Paper,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useMutation, useQuery } from '@tanstack/react-query';
import { useRef, useState } from 'react';
import { Title, useTranslate } from 'react-admin';
import {
  completeReferenceUpload,
  referenceDocuments,
  removeReferenceDocument,
  sendReferenceFile,
  startReferenceUpload,
} from '../api/campusReference';
import type { components } from '../api/schema';
import { RequestError } from './moderation/shared';
import { useIdempotentMutation } from './moderation/useIdempotentMutation';

type Document = components['schemas']['ReferenceDocumentOutput'];
interface Upload {
  file: File;
  title: string;
  startKey: string;
  completeKey: string;
  form?: components['schemas']['ReferenceUploadForm'];
  stored: boolean;
}

export function CampusReferencePage() {
  const t = useTranslate();
  const [editing, edit] = useState<Document>();
  const [removing, remove] = useState<Document>();
  const docs = useQuery({
    queryKey: ['campus-reference-documents'],
    queryFn: ({ signal }) => referenceDocuments(signal),
    refetchInterval: 5000,
  });
  const reload = () => void docs.refetch();
  const deletion = useIdempotentMutation(removeReferenceDocument, () => {
    remove(undefined);
    reload();
  });

  return (
    <Stack spacing={3} sx={{ maxWidth: 780, py: 2 }}>
      <Title title="app.campusReference.title" />
      <Typography variant="h5" component="h1">
        {t('app.campusReference.title')}
      </Typography>
      <DocumentForm
        key={editing?.id ?? 'new'}
        document={editing}
        cancel={() => {
          edit(undefined);
        }}
        saved={() => {
          edit(undefined);
          reload();
        }}
      />
      <RequestError error={docs.error} />
      {docs.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {docs.isSuccess && docs.data.items.length === 0 && (
        <Typography>{t('app.campusReference.empty')}</Typography>
      )}
      {docs.data?.items.map((document) => (
        <Stack key={document.id} component={Paper} variant="outlined" spacing={1} sx={{ p: 2 }}>
          <Typography component="h2" variant="subtitle1">
            {document.title}
          </Typography>
          <Typography variant="body2">
            {t('app.campusReference.version', { version: document.version })}
            {' · '}
            {t(
              docs.data.embeddings_enabled
                ? 'app.campusReference.indexed'
                : 'app.campusReference.textIndex',
              {
                embedded: document.embedded,
                count: document.fragments,
              },
            )}
          </Typography>
          <Stack direction="row" spacing={1}>
            <Button
              onClick={() => {
                edit(document);
              }}
            >
              {t('app.campusReference.replace')}
            </Button>
            <Button
              color="error"
              onClick={() => {
                deletion.reset();
                remove(document);
              }}
            >
              {t('ra.action.delete')}
            </Button>
          </Stack>
        </Stack>
      ))}
      <Dialog
        open={!!removing}
        onClose={() => {
          if (!deletion.isPending) remove(undefined);
        }}
      >
        <DialogTitle>
          {t('app.campusReference.confirmDelete', { title: removing?.title })}
        </DialogTitle>
        <RequestError error={deletion.error} />
        <DialogActions>
          <Button
            disabled={deletion.isPending}
            onClick={() => {
              remove(undefined);
            }}
          >
            {t('ra.action.cancel')}
          </Button>
          <Button
            color="error"
            disabled={deletion.isPending}
            onClick={() => {
              if (removing) deletion.submit(removing.id);
            }}
          >
            {t('ra.action.delete')}
          </Button>
        </DialogActions>
      </Dialog>
    </Stack>
  );
}

function DocumentForm({
  document,
  cancel,
  saved,
}: {
  document?: Document;
  cancel: () => void;
  saved: () => void;
}) {
  const t = useTranslate();
  const [title, setTitle] = useState(document?.title ?? '');
  const [file, setFile] = useState<File>();
  const fileInput = useRef<HTMLInputElement>(null);
  const attempt = useRef<Upload | undefined>(undefined);
  const upload = useMutation({
    mutationFn: async (current: Upload) => {
      current.form ??= await startReferenceUpload(
        { title: current.title, size: current.file.size, document_id: document?.id },
        current.startKey,
      );
      if (!current.stored) {
        await sendReferenceFile(current.form, current.file);
        current.stored = true;
      }
      await completeReferenceUpload(current.form.upload_id, current.completeKey);
    },
    onSuccess: () => {
      attempt.current = undefined;
      setFile(undefined);
      setTitle('');
      if (fileInput.current) fileInput.current.value = '';
      saved();
    },
  });

  return (
    <Stack
      component="form"
      spacing={2}
      onSubmit={(event) => {
        event.preventDefault();
        if (!file?.size || !title.trim() || upload.isPending) return;
        const current = attempt.current;
        if (!current || (current.form && Date.parse(current.form.expires_at) <= Date.now())) {
          attempt.current = {
            file,
            title: title.trim(),
            startKey: crypto.randomUUID(),
            completeKey: crypto.randomUUID(),
            stored: false,
          };
        }
        if (attempt.current) upload.mutate(attempt.current);
      }}
    >
      <Typography variant="h6">
        {t(document ? 'app.campusReference.replace' : 'app.campusReference.add')}
      </Typography>
      <RequestError error={upload.error} />
      <TextField
        required
        label={t('app.campusReference.documentTitle')}
        value={title}
        disabled={upload.isPending}
        onChange={(event) => {
          setTitle(event.target.value);
          attempt.current = undefined;
        }}
      />
      <label>
        {t('app.campusReference.file')}{' '}
        <input
          type="file"
          ref={fileInput}
          accept=".pdf,.docx,.md,.txt"
          disabled={upload.isPending}
          onChange={(event) => {
            setFile(event.target.files?.[0]);
            attempt.current = undefined;
          }}
        />
      </label>
      <Stack direction="row" spacing={1}>
        <Button
          type="submit"
          variant="contained"
          disabled={upload.isPending || !title.trim() || !file?.size}
        >
          {t('app.campusReference.upload')}
        </Button>
        {document && (
          <Button disabled={upload.isPending} onClick={cancel}>
            {t('ra.action.cancel')}
          </Button>
        )}
      </Stack>
    </Stack>
  );
}
