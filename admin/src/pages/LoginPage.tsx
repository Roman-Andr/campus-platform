import { Alert, Box, Button, Card, CardContent, Stack, TextField, Typography } from '@mui/material';
import { useEffect, useState, type SubmitEvent } from 'react';
import { HttpError, LocalesMenuButton, useLocaleState, useLogin, useTranslate } from 'react-admin';
import type { components } from '../api/schema';
import { panelAuth } from '../providers';
import { isProblemDetails } from '../providers/problemDetails';
import { ClientUpdateNotice } from '../layout/ClientUpdateNotice';
import { EnrollmentQr } from './EnrollmentQr';

type Step =
  | { name: 'email' | 'emailCode' | 'verify' | 'setup' }
  | { name: 'confirm'; enrollment: components['schemas']['Enrollment'] }
  | { name: 'recovery'; codes: string[] };

const control = { minHeight: 48, borderRadius: '12px' };
const input = { '& .MuiOutlinedInput-root': { ...control, bgcolor: 'background.paper' } };

export const LoginPage = () => {
  const translate = useTranslate();
  const [locale] = useLocaleState();
  const login = useLogin();
  const [step, setStep] = useState<Step>({ name: 'email' });
  const [email, setEmail] = useState('');
  const [code, setCode] = useState('');
  const [recovery, setRecovery] = useState(false);
  const [pending, setPending] = useState(false);
  const [failure, setFailure] = useState<{ message: string; retryAt?: number }>();
  const [sentAgain, setSentAgain] = useState(false);

  useEffect(
    () =>
      panelAuth.subscribe(() => {
        setStep({ name: 'email' });
        setCode('');
        setRecovery(false);
        setFailure({ message: 'app.login.sessionEnded' });
      }),
    [],
  );

  const run = async (action: () => Promise<void>) => {
    if (pending) return;
    setPending(true);
    setFailure(undefined);
    setSentAgain(false);
    try {
      await action();
    } catch (error) {
      const httpError = error instanceof HttpError ? error : null;
      const problem = httpError && isProblemDetails(httpError.body) ? httpError.body : null;
      const factorStep = step.name !== 'email' && step.name !== 'emailCode';
      if (httpError?.status === 401 && factorStep) {
        setStep({ name: 'email' });
        setCode('');
        setFailure({ message: 'app.login.sessionEnded' });
      } else if (httpError?.status === 403) {
        setStep({ name: 'email' });
        setCode('');
        setFailure({ message: 'app.login.forbidden' });
      } else {
        const retrySeconds = problem && 'retryAfter' in problem ? Number(problem.retryAfter) : 0;
        setFailure({
          message: problem && httpError ? httpError.message : 'app.login.failed',
          retryAt: retrySeconds > 0 ? Date.now() + retrySeconds * 1_000 : undefined,
        });
      }
    } finally {
      setPending(false);
    }
  };

  const submit = (event: SubmitEvent<HTMLFormElement>) => {
    event.preventDefault();
    void run(async () => {
      switch (step.name) {
        case 'email':
          await panelAuth.requestCode(email.trim());
          setStep({ name: 'emailCode' });
          break;
        case 'emailCode': {
          const status = await panelAuth.signIn(email.trim(), code.trim());
          setStep({ name: status.enrolled ? 'verify' : 'setup' });
          break;
        }
        case 'setup':
          setStep({ name: 'confirm', enrollment: await panelAuth.startEnrollment() });
          break;
        case 'confirm': {
          const { codes } = await panelAuth.confirmEnrollment(code.trim());
          setStep({ name: 'recovery', codes });
          break;
        }
        case 'verify':
          await panelAuth.verifyCode(code.trim());
          await login({});
          break;
        case 'recovery':
          await login({});
          break;
      }
      setCode('');
    });
  };

  const codeStep = step.name === 'emailCode' || step.name === 'verify' || step.name === 'confirm';
  const recoveryInput = step.name === 'verify' && recovery;
  const codeLabel =
    step.name === 'emailCode' ? 'emailCode' : recoveryInput ? 'recoveryCode' : 'totpCode';
  const retryAt = failure?.retryAt;
  const retryTime = retryAt
    ? new Intl.DateTimeFormat(locale, {
        dateStyle: 'medium',
        timeStyle: 'medium',
        timeZone: 'UTC',
      }).format(retryAt)
    : undefined;

  return (
    <Box
      component="main"
      sx={{
        minHeight: '100dvh',
        display: 'grid',
        placeItems: 'center',
        p: 2,
        bgcolor: '#fdf8ff',
        color: '#21172b',
        '& .MuiButton-containedPrimary': { bgcolor: '#675080' },
        '& .MuiButton-containedPrimary:hover': { bgcolor: '#523d69' },
        '& :focus-visible': { outline: '2px solid #21172b', outlineOffset: 2 },
      }}
    >
      <Card
        elevation={0}
        sx={{ width: 440, maxWidth: '100%', borderRadius: '20px', bgcolor: '#f0e8f6' }}
      >
        <CardContent sx={{ p: 3 }}>
          <Stack component="form" onSubmit={submit} spacing={2}>
            <Stack direction="row" sx={{ alignItems: 'center', justifyContent: 'space-between' }}>
              <Typography variant="body2" sx={{ fontWeight: 600 }}>
                {translate('app.title')}
              </Typography>
              <LocalesMenuButton />
            </Stack>
            <Typography variant="h5" component="h1" sx={{ fontWeight: 700 }}>
              {translate('app.login.title')}
            </Typography>
            <ClientUpdateNotice />
            {failure && (
              <Alert severity="error">
                {translate(failure.message, { _: failure.message })}
                {retryTime && (
                  <Typography variant="body2">
                    {translate('app.login.retryAt', { date: retryTime })}
                  </Typography>
                )}
              </Alert>
            )}
            {step.name === 'email' && (
              <TextField
                label={translate('app.login.email')}
                type="email"
                autoComplete="email"
                required
                disabled={pending}
                value={email}
                onChange={(event) => {
                  setEmail(event.target.value);
                }}
                sx={input}
              />
            )}
            {step.name === 'emailCode' && (
              <Typography variant="body2">{translate('app.login.emailHelp', { email })}</Typography>
            )}
            {sentAgain && <Alert severity="info">{translate('app.login.sentAgain')}</Alert>}
            {step.name === 'setup' && (
              <Typography variant="body2">{translate('app.login.setupHelp')}</Typography>
            )}
            {step.name === 'confirm' && (
              <Stack spacing={1} sx={{ alignItems: 'flex-start' }}>
                <Typography variant="body2">{translate('app.login.scanHelp')}</Typography>
                <EnrollmentQr uri={step.enrollment.otpauth_uri} />
                <Typography variant="body2">
                  {translate('app.login.manualKey')}{' '}
                  <Box component="code" sx={{ overflowWrap: 'anywhere' }}>
                    {step.enrollment.secret}
                  </Box>
                </Typography>
              </Stack>
            )}
            {step.name === 'recovery' && (
              <>
                <Typography variant="body2">{translate('app.login.recoveryHelp')}</Typography>
                <Box component="ul" sx={{ columns: 2, m: 0, pl: 3 }}>
                  {step.codes.map((item) => (
                    <li key={item}>
                      <code>{item}</code>
                    </li>
                  ))}
                </Box>
              </>
            )}
            {codeStep && (
              <TextField
                key={codeLabel}
                label={translate(`app.login.${codeLabel}`)}
                autoComplete="one-time-code"
                slotProps={{
                  htmlInput: { inputMode: recoveryInput ? 'text' : 'numeric', spellCheck: false },
                }}
                required
                disabled={pending}
                value={code}
                onChange={(event) => {
                  setCode(event.target.value);
                }}
                sx={input}
              />
            )}
            <Button type="submit" variant="contained" loading={pending} sx={control}>
              {translate(`app.login.action.${step.name}`)}
            </Button>
            {step.name === 'verify' && (
              <Button
                disabled={pending}
                sx={control}
                onClick={() => {
                  setRecovery(!recovery);
                  setCode('');
                }}
              >
                {translate(recovery ? 'app.login.useTotp' : 'app.login.useRecovery')}
              </Button>
            )}
            {step.name === 'emailCode' && (
              <Button
                disabled={pending}
                sx={control}
                onClick={() =>
                  void run(async () => {
                    await panelAuth.requestCode(email.trim());
                    setCode('');
                    setSentAgain(true);
                  })
                }
              >
                {translate('app.login.resend')}
              </Button>
            )}
            {step.name !== 'email' && (
              <Button
                disabled={pending}
                sx={control}
                onClick={() => {
                  void panelAuth.cancelSignIn();
                  setStep({ name: 'email' });
                  setFailure(undefined);
                  setCode('');
                  setRecovery(false);
                  setSentAgain(false);
                }}
              >
                {translate('app.login.startOver')}
              </Button>
            )}
          </Stack>
        </CardContent>
      </Card>
    </Box>
  );
};
