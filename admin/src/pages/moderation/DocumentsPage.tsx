import {
  Alert,
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  List,
  ListItem,
  MenuItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { Title, useLocaleState, useTranslate } from 'react-admin';
import { Link, useParams } from 'react-router-dom';
import {
  getDocument,
  publishDocument,
  useDocumentHistory,
  type DocumentDraft,
  type DocumentKind,
  type PublishedDocument,
} from '../../api/moderation';
import { BilingualPreview, LoadMore, RequestError } from './shared';
import { useIdempotentMutation } from './useIdempotentMutation';

const kinds = [
  'community_rules',
  'privacy_policy',
  'personal_data_processing',
  'cross_border_transfer',
] as const satisfies readonly DocumentKind[];

export function DocumentsPage() {
  const t = useTranslate();
  const { documentId } = useParams();
  return (
    <Stack spacing={3} sx={{ maxWidth: 1080, py: 2 }}>
      <Title title="app.documents.title" />
      <Typography variant="h5" component="h1">
        {t('app.documents.title')}
      </Typography>
      {documentId ? <PublishedVersion key={documentId} id={documentId} /> : <History />}
    </Stack>
  );
}

function usePublicationDate() {
  const [locale] = useLocaleState();
  const t = useTranslate();
  const formatter = new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    timeStyle: 'short',
    timeZone: 'UTC',
  });
  return (instant: string) =>
    t('app.documents.publishedAt', { date: formatter.format(new Date(instant)) });
}

function History() {
  const t = useTranslate();
  const date = usePublicationDate();
  const [kind, setKind] = useState<DocumentKind>('community_rules');
  const [editing, setEditing] = useState(false);
  const [published, setPublished] = useState<PublishedDocument>();
  const history = useDocumentHistory(kind);
  const versions = history.data?.pages.flatMap((page) => page.items);
  return (
    <>
      <TextField
        id="document-kind"
        select
        label={t('app.documents.kind')}
        value={kind}
        disabled={editing}
        onChange={(event) => {
          const chosen = kinds.find((item) => item === event.target.value);
          if (chosen) setKind(chosen);
          setPublished(undefined);
        }}
        sx={{ maxWidth: 420 }}
      >
        {kinds.map((item) => (
          <MenuItem key={item} value={item}>
            {t(`app.documents.kinds.${item}`)}
          </MenuItem>
        ))}
      </TextField>
      <Button
        variant="contained"
        sx={{ alignSelf: 'start' }}
        disabled={editing}
        onClick={() => {
          setPublished(undefined);
          setEditing(true);
        }}
      >
        {t('app.documents.new')}
      </Button>
      {published && <PublicationSuccess document={published} />}
      <DocumentEditor
        key={kind}
        open={editing}
        initial={{ kind, text_ru: '', text_en: '' }}
        close={() => {
          setEditing(false);
        }}
        onPublished={setPublished}
      />
      <Typography variant="h6" component="h2">
        {t('app.documents.history')}
      </Typography>
      <RequestError error={history.error} />
      {history.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {versions?.length === 0 && <Typography>{t('app.documents.empty')}</Typography>}
      {versions && (
        <List disablePadding>
          {versions.map((version) => (
            <ListItem key={version.id} disableGutters>
              <Button component={Link} to={`/documents/${version.id}`}>
                {t('app.moderation.version', { version: version.version })}
              </Button>
              <Typography>{date(version.published_at)}</Typography>
            </ListItem>
          ))}
        </List>
      )}
      {history.hasNextPage && (
        <LoadMore pending={history.isFetching} load={() => void history.fetchNextPage()} />
      )}
    </>
  );
}

function PublishedVersion({ id }: { id: string }) {
  const t = useTranslate();
  const date = usePublicationDate();
  const [editing, setEditing] = useState(false);
  const [published, setPublished] = useState<PublishedDocument>();
  const detail = useQuery({
    queryKey: ['admin-document', id],
    queryFn: ({ signal }) => getDocument(id, signal),
  });

  return (
    <>
      <Button component={Link} to="/documents" sx={{ alignSelf: 'start' }}>
        {t('app.documents.history')}
      </Button>
      <RequestError error={detail.error} />
      {detail.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {detail.data && (
        <>
          <Typography variant="h6" component="h2">
            {t(`app.documents.kinds.${detail.data.kind}`)} ·{' '}
            {t('app.moderation.version', { version: detail.data.version })}
          </Typography>
          <Typography>{date(detail.data.published_at)}</Typography>
          <BilingualPreview ru={detail.data.text_ru} en={detail.data.text_en} />
          <Button
            variant="contained"
            sx={{ alignSelf: 'start' }}
            disabled={editing}
            onClick={() => {
              setPublished(undefined);
              setEditing(true);
            }}
          >
            {t('app.documents.fromVersion')}
          </Button>
          {published && <PublicationSuccess document={published} />}
          <DocumentEditor
            open={editing}
            initial={detail.data}
            close={() => {
              setEditing(false);
            }}
            onPublished={setPublished}
          />
        </>
      )}
    </>
  );
}

function PublicationSuccess({ document }: { document: PublishedDocument }) {
  const t = useTranslate();
  return (
    <Alert
      severity="success"
      action={
        <Button component={Link} to={`/documents/${document.id}`} color="inherit">
          {t('app.documents.openVersion')}
        </Button>
      }
    >
      {t('app.documents.published', { version: document.version })}
    </Alert>
  );
}

function DocumentEditor({
  open,
  initial,
  close,
  onPublished,
}: {
  open: boolean;
  initial: DocumentDraft;
  close: () => void;
  onPublished: (document: PublishedDocument) => void;
}) {
  const t = useTranslate();
  const queries = useQueryClient();
  const [ru, setRu] = useState(initial.text_ru);
  const [en, setEn] = useState(initial.text_en);
  const [review, setReview] = useState<DocumentDraft>();
  const mutation = useIdempotentMutation(publishDocument, (document) => {
    queries.setQueryData(['admin-document', document.id], document);
    void queries.invalidateQueries({ queryKey: ['admin-documents', document.kind] });
    setReview(undefined);
    setRu(initial.text_ru);
    setEn(initial.text_en);
    onPublished(document);
    close();
  });
  if (!open) return null;
  const dismiss = () => {
    setReview(undefined);
    mutation.reset();
  };
  return (
    <Stack
      component="form"
      spacing={2}
      onSubmit={(event) => {
        event.preventDefault();
        if (ru.trim() && en.trim()) {
          setReview({ kind: initial.kind, text_ru: ru.trim(), text_en: en.trim() });
        }
      }}
    >
      <TextField
        id="document-ru"
        label={t('app.moderation.ru')}
        required
        multiline
        minRows={4}
        value={ru}
        onChange={(event) => {
          setRu(event.target.value);
        }}
      />
      <TextField
        id="document-en"
        label={t('app.moderation.en')}
        required
        multiline
        minRows={4}
        value={en}
        onChange={(event) => {
          setEn(event.target.value);
        }}
      />
      <Stack direction="row" spacing={1}>
        <Button onClick={close}>{t('ra.action.cancel')}</Button>
        <Button variant="contained" type="submit" disabled={!ru.trim() || !en.trim()}>
          {t('app.documents.review')}
        </Button>
      </Stack>
      {review && (
        <Dialog
          open
          fullWidth
          maxWidth="md"
          onClose={mutation.isPending ? undefined : dismiss}
          aria-labelledby="document-review-title"
        >
          <DialogTitle id="document-review-title">{t('app.documents.reviewTitle')}</DialogTitle>
          <DialogContent>
            <Stack spacing={2}>
              <Typography>{t(`app.documents.kinds.${review.kind}`)}</Typography>
              <Alert severity="warning">
                {t(
                  review.kind === 'cross_border_transfer'
                    ? 'app.documents.optionalImpact'
                    : 'app.documents.requiredImpact',
                )}
              </Alert>
              <BilingualPreview ru={review.text_ru} en={review.text_en} />
              <RequestError error={mutation.error} />
            </Stack>
          </DialogContent>
          <DialogActions>
            <Button disabled={mutation.isPending} onClick={dismiss}>
              {t('app.documents.backToDraft')}
            </Button>
            <Button
              disabled={mutation.isPending}
              variant="contained"
              onClick={() => {
                mutation.submit(review);
              }}
            >
              {t('app.documents.publish')}
            </Button>
          </DialogActions>
        </Dialog>
      )}
    </Stack>
  );
}
