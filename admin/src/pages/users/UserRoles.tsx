import {
  Alert,
  Button,
  List,
  ListItem,
  ListItemText,
  MenuItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useState } from 'react';
import { Confirm, useTranslate } from 'react-admin';
import type { AreaKind } from '../../api/affiliations';
import {
  assignableRoles,
  assignUserRole,
  revokeUserRole,
  type RoleAssignment,
  type RoleInput,
  type UserCard,
} from '../../api/users';
import { RequestError } from '../moderation/shared';
import { useIdempotentMutation } from '../moderation/useIdempotentMutation';
import { refreshAfterRejection, scopeKinds, type ScopeNames } from './shared';

export function UserRoles({
  card,
  names,
  date,
  refresh,
}: {
  card: UserCard;
  names: ScopeNames;
  date: (value: string) => string;
  refresh: () => Promise<void>;
}) {
  const t = useTranslate();
  const { profile, roles } = card;
  const [role, setRole] = useState<RoleInput['role'] | ''>('');
  const [scope, setScope] = useState('');
  const [removal, setRemoval] = useState<RoleAssignment | null>(null);
  const [notice, setNotice] = useState('');
  const [action, setAction] = useState<'assign' | 'revoke'>('assign');
  const active = profile.account_type === 'student' || profile.account_type === 'employee';
  const scopes = scopeKinds.flatMap((kind) => {
    const id = profile[`${kind}_id`];
    return id && profile[`${kind}_affiliation`] === 'confirmed'
      ? [{ kind, id, key: `${kind}:${id}` }]
      : [];
  });
  const availableRoles = assignableRoles.filter(
    (item) => item !== 'headman' || (profile.account_type === 'student' && scopes.length > 0),
  );
  const currentRole = availableRoles.some((item) => item === role) ? role : '';
  const area = scopes.find(({ key }) => scope === key);
  const onError = (error: Error) => refreshAfterRejection(error, refresh);
  const assign = useIdempotentMutation(
    (input: RoleInput, key) => assignUserRole(profile.id, input, key),
    async () => {
      setRole('');
      setScope('');
      setNotice('app.users.assigned');
      await refresh();
    },
    onError,
  );
  const revoke = useIdempotentMutation(
    (assignmentId: string, key) => revokeUserRole(profile.id, assignmentId, key),
    async () => {
      setNotice('app.users.revoked');
      await refresh();
    },
    onError,
  );
  const pending = assign.isPending || revoke.isPending;
  const scopeLabel = (kind: AreaKind, id: string) =>
    `${t(`app.users.${kind}`)} · ${names[kind][id] ?? id}`;
  const roleLabel = (assignment: RoleAssignment) => {
    const scopeText = assignment.dormitory_id
      ? scopeLabel('dormitory', assignment.dormitory_id)
      : assignment.faculty_id
        ? scopeLabel('faculty', assignment.faculty_id)
        : t('app.users.university');
    return `${t(`app.users.roles.${assignment.role}`)} · ${scopeText}`;
  };

  return (
    <Stack spacing={2}>
      <Typography variant="h6" component="h2">
        {t('app.users.roleSection')}
      </Typography>
      {roles.length === 0 ? (
        <Typography>{t('app.users.noRoles')}</Typography>
      ) : (
        <List disablePadding>
          {roles.map((assignment) => (
            <ListItem key={assignment.id} divider sx={{ gap: 2, flexWrap: 'wrap' }}>
              <ListItemText
                primary={roleLabel(assignment)}
                secondary={date(assignment.created_at)}
              />
              <Button
                color="error"
                disabled={pending}
                onClick={() => {
                  setRemoval(assignment);
                }}
              >
                {t('app.users.revoke')}
              </Button>
            </ListItem>
          ))}
        </List>
      )}
      <RequestError error={action === 'assign' ? assign.error : revoke.error} />
      {notice && <Alert severity="success">{t(notice)}</Alert>}
      {active ? (
        <Stack
          component="form"
          direction={{ xs: 'column', sm: 'row' }}
          spacing={2}
          onSubmit={(event) => {
            event.preventDefault();
            if (!currentRole || pending || (currentRole === 'headman' && !area)) return;
            const input: RoleInput = { role: currentRole };
            if (currentRole === 'headman' && area) input[`${area.kind}_id`] = area.id;
            setAction('assign');
            setNotice('');
            assign.submit(input);
          }}
        >
          <TextField
            select
            fullWidth
            required
            disabled={pending}
            label={t('app.users.role')}
            value={currentRole}
            onChange={(event) => {
              setRole(event.target.value as RoleInput['role']);
              setScope('');
            }}
          >
            {availableRoles.map((item) => (
              <MenuItem key={item} value={item}>
                {t(`app.users.roles.${item}`)}
              </MenuItem>
            ))}
          </TextField>
          {currentRole === 'headman' && (
            <TextField
              select
              fullWidth
              required
              disabled={pending}
              label={t('app.users.scope')}
              value={area?.key ?? ''}
              onChange={(event) => {
                setScope(event.target.value);
              }}
            >
              {scopes.map(({ kind, id, key }) => (
                <MenuItem key={key} value={key}>
                  {scopeLabel(kind, id)}
                </MenuItem>
              ))}
            </TextField>
          )}
          <Button
            type="submit"
            variant="contained"
            disabled={pending || !currentRole || (currentRole === 'headman' && !area)}
            sx={{ flexShrink: 0 }}
          >
            {t('app.users.assign')}
          </Button>
        </Stack>
      ) : (
        <Alert severity="info">{t('app.users.accountIneligible')}</Alert>
      )}
      {profile.account_type === 'student' && scopes.length === 0 && (
        <Typography color="text.secondary">{t('app.users.headmanAffiliation')}</Typography>
      )}
      <Confirm
        isOpen={Boolean(removal)}
        title="app.users.confirmRevoke"
        content={removal && <Typography>{roleLabel(removal)}</Typography>}
        confirm="app.users.revoke"
        confirmColor="warning"
        onClose={() => {
          setRemoval(null);
        }}
        onConfirm={() => {
          if (!removal || pending) return;
          setAction('revoke');
          setNotice('');
          revoke.submit(removal.id);
          setRemoval(null);
        }}
      />
    </Stack>
  );
}
