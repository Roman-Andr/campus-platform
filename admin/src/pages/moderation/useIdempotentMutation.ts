import { useMutation } from '@tanstack/react-query';
import { useRef } from 'react';

export function useIdempotentMutation<Input, Output>(
  request: (input: Input, key: string) => Promise<Output>,
  onSuccess: (output: Output) => void | Promise<void>,
  onError?: (error: Error) => void | Promise<void>,
) {
  const attempts = useRef(new Map<string, string>());
  const inFlight = useRef(false);
  const mutation = useMutation({ mutationFn: requestWithKey, onSuccess, onError, retry: false });
  async function requestWithKey({ input, key }: { input: Input; key: string }) {
    const result = await request(input, key);
    attempts.current.delete(JSON.stringify(input));
    return result;
  }
  const submit = (input: Input) => {
    if (inFlight.current) return;
    const body = JSON.stringify(input);
    const key = attempts.current.get(body) ?? crypto.randomUUID();
    attempts.current.set(body, key);
    inFlight.current = true;
    void mutation
      .mutateAsync({ input, key })
      .catch(() => undefined)
      .finally(() => {
        inFlight.current = false;
      });
  };
  return { ...mutation, submit };
}
