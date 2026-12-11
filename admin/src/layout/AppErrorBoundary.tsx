import { Button, Container, Paper, Stack, Typography } from '@mui/material';
import { ErrorBoundary } from '@sentry/react';
import type { PropsWithChildren } from 'react';
import { i18nProvider } from '../i18n';

export const ErrorScreen = () => (
  <Container maxWidth="sm">
    <Stack component={Paper} variant="outlined" role="alert" spacing={2} sx={{ p: 3, my: 4 }}>
      <Typography component="h1" variant="h5">
        {i18nProvider.translate('app.error.title')}
      </Typography>
      <Typography>{i18nProvider.translate('app.error.description')}</Typography>
      <Button
        variant="contained"
        sx={{ alignSelf: 'flex-start' }}
        onClick={() => {
          window.location.reload();
        }}
      >
        {i18nProvider.translate('app.error.reload')}
      </Button>
    </Stack>
  </Container>
);

export const AppErrorBoundary = ({ children }: PropsWithChildren) => (
  <ErrorBoundary fallback={<ErrorScreen />}>{children}</ErrorBoundary>
);
