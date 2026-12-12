import {
  Alert,
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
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
import { PolicyList } from './policyControls';
import { BilingualPreview, RequestError } from './shared';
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
  const history = useDocumentHistory(kind);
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
        }}
        sx={{ maxWidth: 420 }}
      >
        {kinds.map((item) => (
          <MenuItem key={item} value={item}>
            {t(`app.documents.kinds.${item}`)}
          </MenuItem>
        ))}
      </TextField>
      <DocumentPublication
        key={kind}
        editing={editing}
        setEditing={setEditing}
        label={t('app.documents.new')}
        initial={{ kind, text_ru: '', text_en: '' }}
      />
      <Typography variant="h6" component="h2">
        {t('app.documents.history')}
      </Typography>
      <PolicyList
        query={history}
        empty={t('app.documents.empty')}
        renderItem={(version) => (
          <ListItem key={version.id} disableGutters>
            <Button component={Link} to={`/documents/${version.id}`}>
              {t('app.moderation.version', { version: version.version })}
            </Button>
            <Typography>{date(version.published_at)}</Typography>
          </ListItem>
        )}
      />
    </>
  );
}

function PublishedVersion({ id }: { id: string }) {
  const t = useTranslate();
  const date = usePublicationDate();
  const [editing, setEditing] = useState(false);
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
          <DocumentPublication
            editing={editing}
            setEditing={setEditing}
            label={t('app.documents.fromVersion')}
            initial={detail.data}
          />
        </>
      )}
    </>
  );
}

function DocumentPublication({
  editing,
  setEditing,
  label,
  initial,
}: {
  editing: boolean;
  setEditing: (open: boolean) => void;
  label: string;
  initial: DocumentDraft;
}) {
  const t = useTranslate();
  const queries = useQueryClient();
  const [texts, setTexts] = useState(() => ({ ru: initial.text_ru, en: initial.text_en }));
  const { ru, en } = texts;
  const [review, setReview] = useState<DocumentDraft>();
  const [published, setPublished] = useState<PublishedDocument>();
  const mutation = useIdempotentMutation(publishDocument, (document) => {
    queries.setQueryData(['admin-document', document.id], document);
    void queries.invalidateQueries({ queryKey: ['admin-documents', document.kind] });
    setReview(undefined);
    setTexts({ ru: initial.text_ru, en: initial.text_en });
    setPublished(document);
    setEditing(false);
  });
  const dismiss = () => {
    setReview(undefined);
    mutation.reset();
  };
  return (
    <>
      <Button
        variant="contained"
        sx={{ alignSelf: 'start' }}
        disabled={editing}
        onClick={() => {
          setPublished(undefined);
          setEditing(true);
        }}
      >
        {label}
      </Button>
      {published && <PublicationSuccess document={published} />}
      {editing && (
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
          {(['ru', 'en'] as const).map((lang) => (
            <TextField
              key={lang}
              id={`document-${lang}`}
              label={t(`app.moderation.${lang}`)}
              required
              multiline
              minRows={4}
              value={texts[lang]}
              onChange={({ target: { value } }) => {
                setTexts((draft) => ({ ...draft, [lang]: value }));
              }}
            />
          ))}
          <Stack direction="row" spacing={1}>
            <Button
              onClick={() => {
                setEditing(false);
              }}
            >
              {t('ra.action.cancel')}
            </Button>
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
