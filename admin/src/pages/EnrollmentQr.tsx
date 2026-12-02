import { useEffect, useRef } from 'react';
import { useTranslate } from 'react-admin';
import { toCanvas } from 'qrcode';

export const EnrollmentQr = ({ uri }: { uri: string }) => {
  const canvas = useRef<HTMLCanvasElement>(null);
  const translate = useTranslate();

  useEffect(() => {
    if (canvas.current) {
      // The manual setup key remains available if this browser cannot draw the QR.
      void toCanvas(canvas.current, uri, { width: 224 }).catch(() => undefined);
    }
  }, [uri]);

  return (
    <canvas
      ref={canvas}
      role="img"
      aria-label={translate('app.login.qr')}
      style={{ maxWidth: '100%', height: 'auto' }}
    />
  );
};
