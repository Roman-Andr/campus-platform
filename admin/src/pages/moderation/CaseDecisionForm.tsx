import { Button, MenuItem, Paper, Stack, TextField, Typography } from '@mui/material';
import { useState } from 'react';
import { HttpError, useTranslate } from 'react-admin';
import {
  decideCase,
  type Case,
  type Decision,
  type Dispute,
  type DisputeAction,
} from '../../api/moderationQueue';
import { isProblemDetails } from '../../providers/problemDetails';
import { RequestError } from './shared';
import { useIdempotentMutation } from './useIdempotentMutation';

const paymentActions: DisputeAction[] = ['confirm_payment', 'reject_payment'];

function disputeOptions(dispute: Dispute): DisputeAction[] {
  if (dispute.kind === 'payment') return paymentActions;
  if (dispute.kind === 'points') return ['keep', 'reduce_points', 'cancel_points'];
  return dispute.interaction_id ? ['keep', 'lift_no_show', 'complete'] : ['keep', 'lift_no_show'];
}

function revisionOptions(dispute?: Dispute): DisputeAction[] {
  if (dispute?.status !== 'resolved' || dispute.kind === 'points') return [];
  const previous = dispute.action;
  if (dispute.kind === 'payment') {
    return paymentActions.filter((action) => action !== previous);
  }
  if (previous === 'keep' || previous === 'lift_no_show') {
    return disputeOptions(dispute).filter((action) => action !== previous && action !== 'keep');
  }
  return [];
}

const staleDecisions = new Set([
  'complaint_case_version_conflict',
  'complaint_case_decided',
  'dispute_version_conflict',
  'dispute_resolved',
  'dispute_state_conflict',
  'appeal_decided',
]);

export function CaseDecisionForm({
  item,
  sourceDispute,
  disabled,
  onSaved,
  onConflict,
}: {
  item: Case;
  sourceDispute?: Dispute;
  disabled: boolean;
  onSaved: () => Promise<void>;
  onConflict: () => Promise<void>;
}) {
  const t = useTranslate();
  const [action, setAction] = useState('');
  const [replacement, setReplacement] = useState('');
  const [reason, setReason] = useState('');
  const [reduction, setReduction] = useState('');
  const requiresReduction = action === 'reduce_points';
  const reductionUnits = Number(reduction.trim().replace(',', '.')) * 2;
  const originalUnits = item.kind === 'dispute' ? item.data.points_transfer_units : null;
  const invalidReduction =
    requiresReduction &&
    (!Number.isSafeInteger(reductionUnits) ||
      reductionUnits <= 0 ||
      reductionUnits > (originalUnits ?? 0));
  const disputeReview = item.kind === 'appeal' && item.data.target === 'dispute_resolution';
  const revisions = disputeReview ? revisionOptions(sourceDispute) : [];
  const requiresRevision = disputeReview && action === 'upheld';
  const options =
    item.kind === 'complaint'
      ? ['uphold', 'dismiss']
      : item.kind === 'dispute'
        ? disputeOptions(item.data)
        : disputeReview && !revisions.length
          ? ['dismissed']
          : ['upheld', 'dismissed'];

  const mutation = useIdempotentMutation(
    (input: Decision, key) => decideCase(item.data.id, input, key),
    onSaved,
    async (error) => {
      if (
        error instanceof HttpError &&
        error.status === 409 &&
        isProblemDetails(error.body) &&
        staleDecisions.has(error.body.code)
      ) {
        await onConflict();
      }
    },
  );

  const busy = mutation.isPending || disabled;
  const submit = () => {
    if (
      busy ||
      !reason.trim() ||
      !options.includes(action) ||
      invalidReduction ||
      (requiresRevision && !revisions.includes(replacement as DisputeAction))
    )
      return;
    const justification = reason.trim();
    switch (item.kind) {
      case 'complaint':
        if (action === 'uphold' || action === 'dismiss') {
          mutation.submit({
            kind: item.kind,
            data: { version: item.data.version, decision: action, reason: justification },
          });
        }
        break;
      case 'dispute':
        mutation.submit({
          kind: item.kind,
          data: {
            version: item.data.version,
            action: action as DisputeAction,
            ...(requiresReduction && { reduction_units: reductionUnits }),
            reason: justification,
          },
        });
        break;
      case 'appeal':
        if (action === 'upheld' || action === 'dismissed') {
          mutation.submit({
            kind: item.kind,
            data: {
              outcome: action,
              reason: justification,
              ...(requiresRevision && { dispute_action: replacement as DisputeAction }),
            },
          });
        }
        break;
    }
  };

  return (
    <Stack component={Paper} variant="outlined" spacing={2} sx={{ p: 2 }}>
      <Typography component="h2" variant="h6">
        {t('app.queue.review')}
      </Typography>
      {disputeReview && sourceDispute && !revisions.length && (
        <Typography>{t('app.queue.noRevision')}</Typography>
      )}
      <Stack
        component="form"
        spacing={2}
        onSubmit={(event) => {
          event.preventDefault();
          submit();
        }}
      >
        <TextField
          select
          label={t('app.queue.decision')}
          value={action}
          required
          disabled={busy}
          onChange={(event) => {
            setAction(event.target.value);
          }}
        >
          {options.map((option) => (
            <MenuItem key={option} value={option}>
              {t(`app.queue.actions.${option}`)}
            </MenuItem>
          ))}
        </TextField>
        {requiresReduction && (
          <TextField
            label={t('app.queue.pointsReduction')}
            required
            disabled={busy}
            value={reduction}
            onChange={(event) => {
              setReduction(event.target.value);
            }}
            slotProps={{ htmlInput: { inputMode: 'decimal' } }}
            error={Boolean(reduction.trim()) && invalidReduction}
            helperText={t('app.queue.pointsReductionHint')}
          />
        )}
        {requiresRevision && (
          <TextField
            select
            label={t('app.queue.replacement')}
            value={replacement}
            required
            disabled={busy}
            onChange={(event) => {
              setReplacement(event.target.value);
            }}
          >
            {revisions.map((option) => (
              <MenuItem key={option} value={option}>
                {t(`app.queue.actions.${option}`)}
              </MenuItem>
            ))}
          </TextField>
        )}
        <TextField
          label={t('app.queue.justification')}
          value={reason}
          required
          multiline
          disabled={busy}
          onChange={(event) => {
            setReason(event.target.value);
          }}
        />
        <RequestError error={mutation.error} />
        <Button
          type="submit"
          variant="contained"
          sx={{ alignSelf: 'flex-start' }}
          disabled={
            busy ||
            !action ||
            !reason.trim() ||
            invalidReduction ||
            (requiresRevision && !replacement)
          }
        >
          {t('app.queue.submit')}
        </Button>
      </Stack>
    </Stack>
  );
}
