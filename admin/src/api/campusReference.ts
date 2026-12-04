import { config } from '../config';
import { httpClient } from '../providers';
import type { components } from './schema';

type Schemas = components['schemas'];
const root = config.apiUrl + '/admin/reference-documents';

export async function referenceDocuments(signal?: AbortSignal) {
  const { json } = await httpClient(root, { signal });
  return json as Schemas['ReferenceDocumentsOutput'];
}

export async function startReferenceUpload(body: Schemas['ReferenceUploadInput'], key: string) {
  const { json } = await httpClient(root, {
    method: 'POST',
    body: JSON.stringify(body),
    headers: new Headers({ 'Idempotency-Key': key }),
  });
  return json as Schemas['ReferenceUploadForm'];
}

export async function sendReferenceFile(form: Schemas['ReferenceUploadForm'], file: File) {
  const data = new FormData();
  for (const [name, value] of Object.entries(form.fields)) data.append(name, value);
  data.append('file', file);
  const response = await fetch(form.url, { method: 'POST', body: data, credentials: 'omit' });
  if (!response.ok) throw new Error('The object store rejected the upload.');
}

export const completeReferenceUpload = (id: string, key: string) =>
  httpClient(`${root}/uploads/${encodeURIComponent(id)}/complete`, {
    method: 'POST',
    headers: new Headers({ 'Idempotency-Key': key }),
  });

export const removeReferenceDocument = (id: string, key: string) =>
  httpClient(`${root}/${encodeURIComponent(id)}`, {
    method: 'DELETE',
    headers: new Headers({ 'Idempotency-Key': key }),
  });
