import { useQuery, useQueryClient } from '@tanstack/react-query';
import {
  Avatar,
  Button,
  Divider,
  List,
  ListItem,
  ListItemText,
  Paper,
  Stack,
  Typography,
} from '@mui/material';
import { authProvider } from '../../providers';
import { useLocaleState, useTranslate } from 'react-admin';
import { Link } from 'react-router-dom';
import { getCities, getPlaces } from '../../api/affiliations';
import { getUserCard } from '../../api/users';
import { RequestError } from '../moderation/shared';
import { LoginRecovery } from './LoginRecovery';
import { UserHistory } from './UserHistory';
import { scopeKinds, type ScopeNames } from './shared';
import { UserRoles } from './UserRoles';

export function UserCardPage({ id }: { id: string }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const queries = useQueryClient();
  const query = useQuery({
    queryKey: ['admin-user-card', id, locale],
    queryFn: ({ signal }) => getUserCard(id, signal),
    retry: false,
  });
  const card = query.data;
  const cityId = card?.profile.city_id;
  const cities = useQuery({
    queryKey: ['admin-user-cities', locale],
    queryFn: ({ signal }) => getCities(signal),
    enabled: Boolean(cityId),
  });
  const dormitories = useQuery({
    queryKey: ['admin-user-dormitories', locale, cityId],
    queryFn: ({ signal }) => getPlaces('dormitory', cityId ?? '', signal),
    enabled: Boolean(cityId),
  });
  const faculties = useQuery({
    queryKey: ['admin-user-faculties', locale, cityId],
    queryFn: ({ signal }) => getPlaces('faculty', cityId ?? '', signal),
    enabled: Boolean(cityId),
  });
  const city = cities.data?.items.find((item) => item.id === cityId);
  const names: ScopeNames = {
    dormitory: Object.fromEntries(
      (dormitories.data?.items ?? []).map(({ id, name }) => [id, name]),
    ),
    faculty: Object.fromEntries((faculties.data?.items ?? []).map(({ id, name }) => [id, name])),
  };
  const refresh = async () => {
    await Promise.all([
      query.refetch(),
      queries.invalidateQueries({ queryKey: ['admin-users'], refetchType: 'none' }),
      // The current administrator can revoke their own role.
      authProvider.checkAuth().catch(() => undefined),
    ]);
  };
  const formatter = new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    timeStyle: 'medium',
    timeZone: 'UTC',
  });
  const date = (value: string) => `${formatter.format(new Date(value))} (UTC)`;
  const missing = t('app.users.unavailable');

  return (
    <Stack spacing={2}>
      <Button component={Link} to="/users" sx={{ alignSelf: 'start' }}>
        {t('app.users.back')}
      </Button>
      {query.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      <RequestError error={query.error} />
      {card && !query.error && (
        <Stack
          component={Paper}
          variant="outlined"
          spacing={3}
          sx={{ p: { xs: 2, sm: 3 }, overflowWrap: 'anywhere' }}
          divider={<Divider />}
        >
          <Stack spacing={1}>
            <Stack direction="row" spacing={2} sx={{ alignItems: 'center' }}>
              {card.photo && <Avatar src={card.photo.preview_url} aria-hidden />}
              <Typography variant="h5" component="h1">
                {[card.profile.first_name, card.profile.last_name].filter(Boolean).join(' ') ||
                  t('app.users.profile')}
              </Typography>
            </Stack>
            <Typography>{t(`app.users.accountTypes.${card.profile.account_type}`)}</Typography>
            <Typography>{t('app.users.identifier', { id: card.profile.id })}</Typography>
            <Typography>
              {t('app.users.profileEmail', { email: card.profile.email ?? missing })}
            </Typography>
            <Typography>
              {t(
                card.profile.profile_complete
                  ? 'app.users.profileComplete'
                  : 'app.users.profileIncomplete',
              )}
            </Typography>
            <Typography>
              {t('app.users.cityValue', { value: city?.name ?? cityId ?? missing })}
            </Typography>
            {scopeKinds.map((kind) => {
              const areaId = card.profile[`${kind}_id`];
              const state = card.profile[`${kind}_affiliation`];
              return (
                <Typography key={kind}>
                  {t(`app.users.${kind}Value`, {
                    value: areaId ? (names[kind][areaId] ?? areaId) : missing,
                  })}
                  {state && ` · ${t(`app.users.affiliationStates.${state}`)}`}
                </Typography>
              );
            })}
            <Typography>
              {t('app.users.course', { course: card.profile.course ?? missing })}
            </Typography>
            <Typography>
              {t('app.users.skillsCan', {
                skills: card.skills.can.map(({ name }) => name).join(', ') || missing,
              })}
            </Typography>
            <Typography>
              {t('app.users.skillsWants', {
                skills: card.skills.wants.map(({ name }) => name).join(', ') || missing,
              })}
            </Typography>
            <Button
              component={Link}
              to={`/affiliation-cards/${encodeURIComponent(card.profile.id)}`}
              sx={{ alignSelf: 'start' }}
            >
              {t('app.affiliations.title')}
            </Button>
          </Stack>
          <UserRoles card={card} names={names} date={date} refresh={refresh} />
          <LoginRecovery profile={card.profile} refresh={refresh} />
          <UserHistory id={id} kind="interactions" firstPage={card.interactions}>
            {({ items }) => (
              <List disablePadding>
                {items.map((item) => (
                  <ListItem key={item.id} divider>
                    <ListItemText
                      primary={`${t(`app.users.listingTypes.${item.listing_type}`, { _: item.listing_type })} · ${t(`app.users.interactionStatuses.${item.status}`)}`}
                      secondary={[
                        date(item.created_at),
                        t(item.is_listing_author ? 'app.users.author' : 'app.users.participant'),
                        item.stage && t(`app.users.stages.${item.stage}`, { _: item.stage }),
                        t('app.users.listingId', { id: item.listing_id }),
                        t('app.users.identifier', { id: item.id }),
                      ]
                        .filter(Boolean)
                        .join(' · ')}
                    />
                  </ListItem>
                ))}
              </List>
            )}
          </UserHistory>
          <UserHistory id={id} kind="complaints" firstPage={card.complaints}>
            {({ items }) => (
              <List disablePadding>
                {items.map((item) => (
                  <ListItem key={item.id} divider>
                    <ListItemText
                      primary={`${t(`app.users.complaintTargets.${item.target_type}`)} · ${t(`app.users.complaintStatuses.${item.status}`)}`}
                      secondary={[
                        date(item.opened_at),
                        item.is_reporter && t('app.users.reporter'),
                        item.is_subject && t('app.users.subject'),
                        t('app.users.caseId', { id: item.id }),
                      ]
                        .filter(Boolean)
                        .join(' · ')}
                    />
                  </ListItem>
                ))}
              </List>
            )}
          </UserHistory>
          <UserHistory id={id} kind="blocks" firstPage={card.blocks}>
            {({ items }) => (
              <List disablePadding>
                {items.map((item) => (
                  <ListItem key={item.decision_id} divider>
                    <ListItemText
                      primary={t(item.active ? 'app.users.blockActive' : 'app.users.blockInactive')}
                      secondary={[
                        t('app.users.blockStarted', { date: date(item.created_at) }),
                        item.ends_at
                          ? t('app.users.blockEnds', { date: date(item.ends_at) })
                          : t('app.users.blockIndefinite'),
                        item.lifted_at &&
                          t('app.users.blockLifted', { date: date(item.lifted_at) }),
                        t('app.users.decisionId', { id: item.decision_id }),
                      ]
                        .filter(Boolean)
                        .join(' · ')}
                    />
                  </ListItem>
                ))}
              </List>
            )}
          </UserHistory>
        </Stack>
      )}
    </Stack>
  );
}
