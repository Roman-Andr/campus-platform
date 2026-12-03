import {
  Alert,
  Button,
  Checkbox,
  FormControlLabel,
  MenuItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useState } from 'react';
import { useGetIdentity, useTranslate } from 'react-admin';
import { recoverUserLogin, type RecoveryInput, type UserCard } from '../../api/users';
import { RequestError } from '../moderation/shared';
import { useIdempotentMutation } from '../moderation/useIdempotentMutation';
import { refreshAfterRejection } from './shared';

const documents = [
  'student_id',
  'pass',
] as const satisfies readonly RecoveryInput['document_type'][];

function RecoveryForm({
  profile,
  refresh,
}: {
  profile: UserCard['profile'];
  refresh: () => Promise<void>;
}) {
  const t = useTranslate();
  const [replaced, setReplaced] = useState(profile.email ?? '');
  const [email, setEmail] = useState('');
  const [document, setDocument] = useState<RecoveryInput['document_type'] | ''>('');
  const [confirmed, setConfirmed] = useState(false);
  const [success, setSuccess] = useState('');
  const mutation = useIdempotentMutation(
    async (input: RecoveryInput, key) => {
      await recoverUserLogin(profile.id, input, key);
      return input;
    },
    async (input) => {
      setSuccess(input.new_email);
      setReplaced(input.new_email);
      setEmail('');
      setDocument('');
      setConfirmed(false);
      await refresh();
    },
    (error) => refreshAfterRejection(error, refresh),
  );
  const active = profile.account_type === 'student' || profile.account_type === 'employee';
  const newEmail = email.trim().toLowerCase();
  const oldEmail = replaced.trim().toLowerCase();
  const canSubmit = confirmed && document && oldEmail && newEmail && oldEmail !== newEmail;
  return (
    <Stack
      component="form"
      spacing={2}
      onSubmit={(event) => {
        event.preventDefault();
        if (!canSubmit || mutation.isPending) return;
        setSuccess('');
        mutation.submit({ replaced_email: oldEmail, new_email: newEmail, document_type: document });
      }}
    >
      <Typography>{t(active ? 'app.users.corporateHint' : 'app.users.personalHint')}</Typography>
      <Alert severity="warning">{t('app.users.recoveryWarning')}</Alert>
      <TextField
        type="email"
        autoComplete="off"
        required
        disabled={mutation.isPending}
        label={t('app.users.replacedEmail')}
        value={replaced}
        onChange={(event) => {
          setReplaced(event.target.value);
        }}
      />
      <TextField
        type="email"
        autoComplete="off"
        required
        disabled={mutation.isPending}
        label={t('app.users.newEmail')}
        value={email}
        error={Boolean(newEmail && newEmail === oldEmail)}
        helperText={newEmail && newEmail === oldEmail ? t('app.users.differentEmail') : undefined}
        onChange={(event) => {
          setEmail(event.target.value);
        }}
      />
      <TextField
        select
        required
        disabled={mutation.isPending}
        label={t('app.users.document')}
        value={document}
        onChange={(event) => {
          setDocument(event.target.value as RecoveryInput['document_type']);
        }}
      >
        {documents.map((kind) => (
          <MenuItem key={kind} value={kind}>
            {t(`app.users.documents.${kind}`)}
          </MenuItem>
        ))}
      </TextField>
      <FormControlLabel
        control={
          <Checkbox
            checked={confirmed}
            onChange={(_, checked) => {
              setConfirmed(checked);
            }}
          />
        }
        disabled={mutation.isPending}
        label={t('app.users.inPerson')}
      />
      <RequestError error={mutation.error} />
      {success && <Alert severity="success">{t('app.users.recovered', { email: success })}</Alert>}
      <Button
        type="submit"
        variant="contained"
        disabled={!canSubmit || mutation.isPending}
        sx={{ alignSelf: 'start' }}
      >
        {t('app.users.recover')}
      </Button>
    </Stack>
  );
}

export function LoginRecovery({
  profile,
  refresh,
}: {
  profile: UserCard['profile'];
  refresh: () => Promise<void>;
}) {
  const t = useTranslate();
  const identity = useGetIdentity();
  return (
    <Stack spacing={2}>
      <Typography variant="h6" component="h2">
        {t('app.users.recovery')}
      </Typography>
      {identity.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      <RequestError error={identity.error} />
      {identity.data &&
        (String(identity.data.id) === profile.id ? (
          <Alert severity="info">{t('app.users.selfRecovery')}</Alert>
        ) : (
          <RecoveryForm profile={profile} refresh={refresh} />
        ))}
    </Stack>
  );
}
