import {
  Alert,
  Button,
  FormControlLabel,
  LinearProgress,
  Paper,
  Stack,
  Switch,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableRow,
  TextField,
  Typography,
} from '@mui/material';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useRef, useState, type SubmitEvent } from 'react';
import { useLocaleState, useNotify, useTranslate } from 'react-admin';
import {
  aiSettingsKey,
  saveAiSettings,
  useAiSettings,
  type AiPolicy,
  type AiSettingsReport,
} from '../api/aiSettings';
import { RequestError } from './moderation/shared';

const quotaFields = [
  ['daily_requests', 'dailyRequests', 1],
  ['daily_tokens', 'dailyTokens', 1],
  ['monthly_tokens', 'monthlyQuota', 1],
  ['embedding_reserve', 'embeddingReserve', 0],
] as const;

function SettingsForm({ version, policy }: Pick<AiSettingsReport, 'version' | 'policy'>) {
  const t = useTranslate();
  const notify = useNotify();
  const queries = useQueryClient();
  const [enabled, setEnabled] = useState(policy.enabled);
  const lastAttempt = useRef<{ body: string; key: string } | null>(null);
  const mutation = useMutation({
    mutationFn: (updated: AiPolicy) => {
      const body = JSON.stringify(updated);
      if (lastAttempt.current?.body !== body) {
        lastAttempt.current = { body, key: crypto.randomUUID() };
      }
      return saveAiSettings(updated, version, lastAttempt.current.key);
    },
    onSuccess: async () => {
      lastAttempt.current = null;
      await queries.invalidateQueries({ queryKey: aiSettingsKey });
      notify('app.aiSettings.saved', { type: 'success' });
    },
  });

  function submit(event: SubmitEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    mutation.mutate({
      enabled,
      daily_requests: Number(data.get('daily_requests')),
      daily_tokens: Number(data.get('daily_tokens')),
      monthly_tokens: Number(data.get('monthly_tokens')),
      embedding_reserve: Number(data.get('embedding_reserve')),
    });
  }

  return (
    <Stack component={Paper} variant="outlined" sx={{ p: 2 }} spacing={2}>
      <Typography component="h2" variant="h6">
        {t('app.aiSettings.controls')}
      </Typography>
      <Stack component="form" spacing={2} onSubmit={submit} sx={{ alignItems: 'flex-start' }}>
        <FormControlLabel
          control={
            <Switch
              checked={enabled}
              disabled={mutation.isPending}
              onChange={(event) => {
                setEnabled(event.target.checked);
              }}
            />
          }
          label={t('app.aiSettings.enabled')}
        />
        <Stack
          direction={{ xs: 'column', sm: 'row' }}
          useFlexGap
          sx={{ flexWrap: 'wrap' }}
          spacing={2}
        >
          {quotaFields.map(([name, label, min]) => (
            <TextField
              key={name}
              name={name}
              label={t(`app.aiSettings.${label}`)}
              defaultValue={policy[name]}
              type="number"
              required
              disabled={mutation.isPending}
              slotProps={{ htmlInput: { min, step: 1 } }}
            />
          ))}
        </Stack>
        <RequestError error={mutation.error} />
        <Button type="submit" variant="contained" disabled={mutation.isPending}>
          {t('ra.action.save')}
        </Button>
      </Stack>
    </Stack>
  );
}

function UsageReport({ report }: { report: AiSettingsReport }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const number = new Intl.NumberFormat(locale);
  const percent = new Intl.NumberFormat(locale, { style: 'percent', maximumFractionDigits: 2 });
  const date = new Intl.DateTimeFormat(locale, { dateStyle: 'medium', timeZone: 'UTC' });
  const unallocated =
    report.chat_tokens +
    report.embedding_tokens -
    report.daily.reduce((sum, day) => sum + day.chat_tokens + day.embedding_tokens, 0);

  return (
    <Stack component={Paper} variant="outlined" sx={{ p: 2 }} spacing={2}>
      <Typography component="h2" variant="h6">
        {t('app.aiSettings.monthlyUsage', { month: date.format(new Date(report.month)) })}
      </Typography>
      <Stack component="dl" sx={{ m: 0 }} spacing={0.5}>
        <Typography component="dt">{t('app.aiSettings.chatModel')}</Typography>
        <Typography component="dd">
          {[report.chat_provider, report.chat_model].filter(Boolean).join(' / ') ||
            t('app.aiSettings.unconfigured')}
        </Typography>
        <Typography component="dt">{t('app.aiSettings.embeddingModel')}</Typography>
        <Typography component="dd">
          {[report.embedding_provider, report.embedding_model].filter(Boolean).join(' / ') ||
            t('app.aiSettings.unconfigured')}
        </Typography>
      </Stack>
      <Typography>
        {t('app.aiSettings.monthlySpend', {
          chat: number.format(report.chat_tokens),
          embeddings: number.format(report.embedding_tokens),
          used: percent.format(report.quota_percent / 100),
          quota: number.format(report.policy.monthly_tokens),
        })}
      </Typography>
      {!report.policy.enabled && <Alert severity="info">{t('app.aiSettings.disabled')}</Alert>}
      {report.monthly_exhausted ? (
        <Alert severity="error">
          {t('app.aiSettings.exhausted', { date: date.format(new Date(report.resets_on)) })}
        </Alert>
      ) : (
        report.chat_quota_exhausted && (
          <Alert severity="info">{t('app.aiSettings.chatExhausted')}</Alert>
        )
      )}
      {report.warning_sent ? (
        <Alert severity="warning">{t('app.aiSettings.warningSent')}</Alert>
      ) : (
        report.quota_percent >= report.alert_percent && (
          <Alert severity="warning">
            {t('app.aiSettings.thresholdReached', {
              percent: percent.format(report.alert_percent / 100),
            })}
          </Alert>
        )
      )}
      <Typography component="h3" variant="subtitle1" id="ai-daily-usage">
        {t('app.aiSettings.dailyUsage')}
      </Typography>
      {unallocated > 0 && (
        <Typography>
          {t('app.aiSettings.unallocated', { tokens: number.format(unallocated) })}
        </Typography>
      )}
      {report.daily.length === 0 ? (
        <Typography>{t('app.aiSettings.noDailyUsage')}</Typography>
      ) : (
        <Table size="small" aria-labelledby="ai-daily-usage">
          <TableHead>
            <TableRow>
              <TableCell>{t('app.aiSettings.day')}</TableCell>
              <TableCell align="right">{t('app.aiSettings.chatTokens')}</TableCell>
              <TableCell align="right">{t('app.aiSettings.embeddingTokens')}</TableCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {report.daily.map((day) => (
              <TableRow key={day.day}>
                <TableCell component="th" scope="row">
                  {date.format(new Date(day.day))}
                </TableCell>
                <TableCell align="right">{number.format(day.chat_tokens)}</TableCell>
                <TableCell align="right">{number.format(day.embedding_tokens)}</TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}
    </Stack>
  );
}

export function AiSettingsPage() {
  const t = useTranslate();
  const { data, error, isFetching, refetch } = useAiSettings();
  return (
    <Stack spacing={2} sx={{ p: 2 }}>
      <Stack direction="row" sx={{ alignItems: 'center', justifyContent: 'space-between' }}>
        <Typography component="h1" variant="h4">
          {t('app.aiSettings.title')}
        </Typography>
        <Button onClick={() => void refetch()} disabled={isFetching}>
          {t('ra.action.refresh')}
        </Button>
      </Stack>
      {isFetching && <LinearProgress aria-label={t('ra.message.loading')} />}
      {error ? (
        <RequestError error={error} />
      ) : (
        data && (
          <>
            <UsageReport report={data} />
            <SettingsForm key={data.version} version={data.version} policy={data.policy} />
          </>
        )
      )}
    </Stack>
  );
}
