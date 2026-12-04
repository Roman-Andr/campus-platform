import { ForumEvidence } from './ForumEvidence';
import { Alert, Button, Chip, LinearProgress, Paper, Stack, Typography } from '@mui/material';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { useGetIdentity, useLocaleState, useTranslate } from 'react-admin';
import { Link } from 'react-router-dom';
import {
  casePath,
  caseQueryKey,
  queueQueryKey,
  readCase,
  type Appeal,
  type Case,
  type CaseKind,
  type Complaint,
  type Dispute,
} from '../../api/moderationQueue';
import { CaseDecisionForm } from './CaseDecisionForm';
import { ComplaintMessages, DisputeChat, DisputePhoto, EvidenceToggle } from './CaseEvidence';
import { CaseTime, Field, Value } from './caseFields';
import { RequestError } from './shared';
import { PostEvidence } from './PostEvidence';

function pending(item: Case) {
  return item.kind === 'appeal' ? item.data.outcome === null : item.data.status === 'open';
}

function ownCase(item: Case, userId?: string) {
  if (!userId) return false;
  switch (item.kind) {
    case 'complaint':
      return (
        item.data.author_id === userId || item.data.complaints.some((c) => c.reporter_id === userId)
      );
    case 'dispute':
      return item.data.participants.includes(userId);
    case 'appeal':
      return item.data.appellant_id === userId;
  }
}

export function CaseCard({ kind, id }: { kind: CaseKind; id: string }) {
  const t = useTranslate();
  const client = useQueryClient();
  const identity = useGetIdentity();
  const [notice, setNotice] = useState<'saved' | 'conflict'>();
  const [revision, setRevision] = useState(0);
  const queryKey = caseQueryKey(kind, id);
  const query = useQuery({
    queryKey,
    queryFn: ({ signal }) => readCase(kind, id, signal),
    gcTime: 0,
    retry: false,
  });

  const item = query.data;
  const userId = identity.data ? String(identity.data.id) : undefined;
  const appeal = item?.kind === 'appeal' ? item.data : undefined;
  const recused = Boolean(
    appeal && userId && (appeal.source_actor_id === userId || appeal.appellant_id === userId),
  );
  const sourceId =
    appeal?.target === 'dispute_resolution' && appeal.outcome === null && !recused
      ? appeal.source_object_id
      : null;
  const source = useQuery({
    queryKey: caseQueryKey('dispute', sourceId ?? ''),
    queryFn: ({ signal }) => readCase('dispute', sourceId ?? '', signal),
    enabled: Boolean(sourceId && userId && !query.isError),
    gcTime: 0,
    retry: false,
  });

  if (query.isPending) return <LinearProgress />;
  if (query.isError || !item) {
    return (
      <Stack sx={{ alignItems: 'flex-start' }}>
        <RequestError error={query.error} />
        <Button onClick={() => void query.refetch()}>{t('app.queue.retry')}</Button>
      </Stack>
    );
  }
  const open = pending(item);
  const refresh = async (message: 'saved' | 'conflict') => {
    await Promise.all([
      query.refetch(),
      client.invalidateQueries({ queryKey: queueQueryKey }),
      sourceId ? source.refetch() : undefined,
    ]);
    setRevision((value) => value + 1);
    setNotice(message);
  };

  return (
    <>
      {notice && (
        <Alert severity={notice === 'saved' ? 'success' : 'warning'}>
          {t(`app.queue.${notice}`)}
        </Alert>
      )}
      <Stack component={Paper} variant="outlined" spacing={1} sx={{ p: 2 }}>
        <Typography component="h2" variant="h6">
          <Value value={item.kind} /> · {id}
        </Typography>
        <Stack direction="row" spacing={1} sx={{ flexWrap: 'wrap' }}>
          <Chip
            label={
              <Value
                value={item.kind === 'appeal' ? (item.data.outcome ?? 'open') : item.data.status}
              />
            }
          />
          {ownCase(item, userId) && <Chip color="warning" label={t('app.queue.ownCase')} />}
          {open && item.data.overdue && <Chip color="error" label={t('app.queue.overdue')} />}
          {!open && item.kind === 'appeal' && <Chip label={t('app.queue.final')} />}
        </Stack>
        <Field name="opened">
          <CaseTime iso={item.kind === 'appeal' ? item.data.created_at : item.data.opened_at} />
        </Field>
        <Field name="deadline">
          <CaseTime iso={item.data.deadline_at} />
        </Field>
        {item.kind === 'complaint' && <ComplaintDetails complaint={item.data} />}
        {item.kind === 'dispute' && <DisputeDetails dispute={item.data} />}
        {item.kind === 'appeal' && <AppealDetails appeal={item.data} />}
      </Stack>
      <RequestError error={identity.error} />
      {open && recused && <Alert severity="info">{t('app.queue.recused')}</Alert>}
      {open && !recused && userId && (
        <>
          <RequestError error={source.error} />
          {sourceId && source.isPending && <LinearProgress />}
          <CaseDecisionForm
            key={`${String(revision)}:${'version' in item.data ? String(item.data.version) : ''}`}
            item={item}
            sourceDispute={source.data?.kind === 'dispute' ? source.data.data : undefined}
            disabled={query.isFetching || Boolean(sourceId && source.isFetching)}
            onSaved={() => refresh('saved')}
            onConflict={() => refresh('conflict')}
          />
        </>
      )}
    </>
  );
}

function ComplaintDetails({ complaint }: { complaint: Complaint }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  return (
    <>
      <Field name="subject">
        <Value value={complaint.target_type} /> · {complaint.target_id}
      </Field>
      <Field name="author">{complaint.author_id}</Field>
      {(complaint.target_type === 'publication' || complaint.target_type === 'comment') && (
        <EvidenceToggle label={t('app.communities.evidence')}>
          <ForumEvidence
            caseId={complaint.id}
            allowDelete={complaint.status === 'upheld'}
            fallback={
              complaint.target_type === 'publication' && (
                <PostEvidence
                  id={complaint.target_id}
                  allowDelete={complaint.status === 'upheld'}
                />
              )
            }
          />
        </EvidenceToggle>
      )}
      {complaint.hidden_at && (
        <Field name="hiddenAt">
          <CaseTime iso={complaint.hidden_at} />
        </Field>
      )}
      {complaint.decided_at && (
        <Field name="decided">
          <CaseTime iso={complaint.decided_at} />
        </Field>
      )}
      {complaint.decision_reason && <Field name="justification">{complaint.decision_reason}</Field>}
      <Typography component="h3" variant="subtitle1">
        {t('app.queue.complaints')}
      </Typography>
      {complaint.complaints.map((entry) => (
        <Stack key={entry.id} spacing={0.5} component={Paper} variant="outlined" sx={{ p: 1.5 }}>
          <Typography sx={{ fontWeight: 'bold' }}>
            {locale === 'ru' ? entry.reason_name_ru : entry.reason_name_en}
          </Typography>
          <Field name="rulesClause">{entry.rules_clause}</Field>
          <Field name="reporter">{entry.reporter_id}</Field>
          <Field name="opened">
            <CaseTime iso={entry.created_at} />
          </Field>
          {entry.comment && <Field name="statement">{entry.comment}</Field>}
          {complaint.status === 'open' && complaint.target_type === 'message' && (
            <EvidenceToggle label={t('app.queue.attachedMessages')}>
              <ComplaintMessages
                path={`${casePath('complaint', complaint.id)}/complaints/${entry.id}/messages`}
              />
            </EvidenceToggle>
          )}
        </Stack>
      ))}
    </>
  );
}

function DisputeDetails({ dispute }: { dispute: Dispute }) {
  const t = useTranslate();
  const path = casePath('dispute', dispute.id);
  const [locale] = useLocaleState();
  const formatPoints = (units: number) => new Intl.NumberFormat(locale).format(units / 2);
  return (
    <>
      <Field name="subject">
        <Value value={dispute.kind} /> · {dispute.listing_id}
      </Field>
      <Field name="participants">{dispute.participants.join(', ')}</Field>
      <Field name="eventAt">
        <CaseTime iso={dispute.event_at} />
      </Field>
      {dispute.statement && <Field name="statement">{dispute.statement}</Field>}
      {dispute.points_transfer_units != null && (
        <Field name="pointsOriginal">{formatPoints(dispute.points_transfer_units)}</Field>
      )}
      {dispute.payment && (
        <Field name="payment">
          <Value value={dispute.payment.status} /> · <CaseTime iso={dispute.payment.claimed_at} />
        </Field>
      )}
      {dispute.marks.map((mark) => (
        <Field key={mark.id} name="mark">
          <Value value={mark.kind} /> · <Value value={mark.status} /> · {mark.subject_id}
          {' · '}
          <CaseTime iso={mark.created_at} />
          {mark.reason && ` · ${mark.reason}`}
        </Field>
      ))}
      {dispute.resolved_at && (
        <Field name="decided">
          <CaseTime iso={dispute.resolved_at} />
        </Field>
      )}
      {dispute.action && <Field name="decision">{t(`app.queue.actions.${dispute.action}`)}</Field>}
      {dispute.resolution && <Field name="justification">{dispute.resolution}</Field>}
      <Typography component="h3" variant="subtitle1">
        {t('app.queue.history')}
      </Typography>
      {!dispute.history.length && <Typography>{t('app.queue.noHistory')}</Typography>}
      {dispute.history.map((event) => (
        <Stack key={event.id} component={Paper} variant="outlined" spacing={0.5} sx={{ p: 1.5 }}>
          <Typography>
            <CaseTime iso={event.created_at} /> · <Value value={event.action} />
          </Typography>
          <Field name="status">
            {event.previous_status && (
              <>
                <Value value={event.previous_status} /> →{' '}
              </>
            )}
            <Value value={event.status} />
          </Field>
          {event.actor_id && <Field name="actor">{event.actor_id}</Field>}
          {event.reason && (
            <Field name="justification">
              {event.reason === 'points_monthly_limit' ? (
                <Value value={event.reason} />
              ) : (
                event.reason
              )}
            </Field>
          )}
          {typeof event.details?.requested_units === 'number' &&
            event.details.requested_units > 0 &&
            typeof event.details.refunded_units === 'number' && (
              <Field name="pointsRefunded">
                {formatPoints(event.details.refunded_units)} /{' '}
                {formatPoints(event.details.requested_units)}
                {typeof event.details.limit === 'string' && (
                  <>
                    {' '}
                    · <Value value={event.details.limit} />
                  </>
                )}
              </Field>
            )}
          {event.offline_qr && <Typography>{t('app.queue.offlineQr')}</Typography>}
          {event.via_assistant && <Typography>{t('app.queue.viaAssistant')}</Typography>}
        </Stack>
      ))}
      {dispute.status === 'open' && dispute.interaction_id && (
        <EvidenceToggle label={t('app.queue.interactionChat')}>
          <DisputeChat path={`${path}/chat/messages`} />
        </EvidenceToggle>
      )}
      {dispute.attachment_file_ids?.map((id, index) => (
        <EvidenceToggle key={id} label={t('app.queue.photoNumber', { number: index + 1 })}>
          <DisputePhoto path={`${path}/attachments/${id}`} />
        </EvidenceToggle>
      ))}
    </>
  );
}

function AppealDetails({ appeal }: { appeal: Appeal }) {
  const t = useTranslate();
  return (
    <>
      <Field name="subject">
        <Value value={appeal.target} />
      </Field>
      <Field name="appellant">{appeal.appellant_id}</Field>
      <Field name="statement">{appeal.reason}</Field>
      <Field name="originalDecision">
        <CaseTime iso={appeal.source_occurred_at} /> · {appeal.decision_id}
      </Field>
      {appeal.source_actor_id && <Field name="actor">{appeal.source_actor_id}</Field>}
      {appeal.source_reason && <Field name="originalReason">{appeal.source_reason}</Field>}
      {appeal.target === 'dispute_resolution' && appeal.source_object_id && (
        <Button
          component={Link}
          to={`/moderation-queue/dispute/${appeal.source_object_id}`}
          sx={{ alignSelf: 'flex-start' }}
        >
          {t('app.queue.sourceDispute')}
        </Button>
      )}
      {appeal.decided_at && (
        <Field name="decided">
          <CaseTime iso={appeal.decided_at} />
        </Field>
      )}
      {appeal.decision_reason && <Field name="justification">{appeal.decision_reason}</Field>}
      {appeal.dispute_action && (
        <Field name="replacement">{t(`app.queue.actions.${appeal.dispute_action}`)}</Field>
      )}
    </>
  );
}
