'use client';

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { adminRequest } from '../../lib/admin-api';
import { formatDate, formatMinor } from '../../lib/admin-format';
import type { Listing } from '../../lib/types';

const labels = { open: 'Open', under_review: 'Under review', resolved: 'Resolved' };
type Status = keyof typeof labels;
type Party = 'driver' | 'mechanic';
interface DisputeRow { id: string; jobId: string; reason: string; status: Status; createdAt: string }
interface DisputeDetail extends DisputeRow {
  description: string; decision?: Party; explanation?: string; resolvedAt?: string;
  driver: { id: string; name?: string }; mechanic: { id: string; name?: string };
  job: { status: string; description: string; agreedTotalMinor?: number; bookedCommissionMinor?: number;
    bid: { id: string; status: string; totalMinor?: number } } | null;
  audit: { id: string; adminId: string; action: string; reason: string; at: string;
    previous: { disputeStatus: Status }; next: { disputeStatus: Status } }[];
}
const control = 'rounded-lg bg-brand-surfaceVariant border border-brand-border px-3 py-2 disabled:opacity-50';
const card = 'rounded-xl border border-brand-border bg-brand-surfaceVariant p-4';
const message = (cause: unknown) => cause instanceof Error ? cause.message : 'Unable to load disputes. Please retry.';

function CaseDetail({ id, changed }: { id: string; changed: () => void }) {
  const [data, setData] = useState<DisputeDetail | null>(null);
  const [revision, refresh] = useState(0);
  const [error, setError] = useState('');
  const [saving, setSaving] = useState(false);
  const [decision, setDecision] = useState<Party | ''>('');
  const [explanation, setExplanation] = useState('');

  useEffect(() => {
    const request = new AbortController();
    adminRequest<{ data: DisputeDetail }>(`/disputes/${id}`, { signal: request.signal })
      .then(result => { if (!request.signal.aborted) setData(result.data); })
      .catch(cause => { if (!request.signal.aborted) setError(message(cause)); });
    return () => request.abort();
  }, [id, revision]);

  async function submit() {
    if (!data || saving || data.status === 'resolved') return;
    const resolving = data.status === 'under_review';
    const question = resolving
      ? `Resolve permanently in favour of the ${decision === 'driver' ? 'Driver and cancel the job' : 'Mechanic and complete the job'}?`
      : 'Move this dispute to under review?';
    if (!window.confirm(question)) return;
    setSaving(true); setError('');
    try {
      await adminRequest(`/disputes/${id}/${resolving ? 'resolve' : 'review'}`, {
        method: 'PATCH', body: JSON.stringify(resolving ? { decision, explanation: explanation.trim() } : {}),
      });
      setExplanation(''); setDecision('');
    } catch (cause) {
      setError(message(cause));
    } finally {
      setData(null); refresh(old => old + 1); changed(); setSaving(false);
    }
  }

  return <section className={`${card} min-w-0 space-y-4`} aria-label="Dispute details">
    <div className="flex flex-wrap justify-between gap-2"><h2 className="text-lg font-semibold">Dispute details</h2>
      <button className={control} disabled={saving} onClick={() => { setData(null); setError(''); refresh(old => old + 1); }}>Refresh details</button></div>
    {error && <p role="alert" className="text-red-300">{error}</p>}
    {!data && !error && <p role="status">Loading dispute…</p>}
    {data && <>
      <p><span className="rounded bg-slate-800 px-2 py-1">{labels[data.status]}</span> <span className="text-slate-400">{formatDate(data.createdAt)}</span></p>
      <p className="font-semibold break-words">{data.reason}</p>
      <p className="whitespace-pre-wrap break-words">{data.description}</p>
      <dl className="grid gap-2 text-sm">
        <div><dt className="text-slate-400">Driver</dt><dd>{data.driver.name || 'Name unavailable'} · {data.driver.id}</dd></div>
        <div><dt className="text-slate-400">Mechanic</dt><dd>{data.mechanic.name || 'Name unavailable'} · {data.mechanic.id}</dd></div>
        <div><dt className="text-slate-400">Related job</dt><dd><Link className="text-sky-300 underline" href={`/jobs/${data.jobId}`}>{data.jobId}</Link>{data.job && ` · ${data.job.status.replaceAll('_', ' ')}`}</dd></div>
        {data.job ? <>
          <div><dt className="text-slate-400">Job description</dt><dd className="break-words">{data.job.description}</dd></div>
          <div><dt className="text-slate-400">Accepted bid</dt><dd>{data.job.bid.id} · {formatMinor(data.job.bid.totalMinor)}</dd></div>
          <div><dt className="text-slate-400">Agreed total</dt><dd>{formatMinor(data.job.agreedTotalMinor)}</dd></div>
          {data.job.bookedCommissionMinor != null && <div><dt className="text-slate-400">Booked commission</dt><dd>{formatMinor(data.job.bookedCommissionMinor)}</dd></div>}
        </> : <div><dt>Job and bid records unavailable.</dt></div>}
      </dl>
      {data.status === 'resolved' && <div>
        <h3 className="font-semibold">Decision in favour of the {data.decision === 'driver' ? 'Driver' : 'Mechanic'}</h3>
        <p className="whitespace-pre-wrap break-words">{data.explanation}</p><p className="text-slate-400">{formatDate(data.resolvedAt)}</p>
      </div>}
      {data.status !== 'resolved' && <form className="grid gap-3" onSubmit={event => { event.preventDefault(); void submit(); }}>
        {data.status === 'under_review' && <>
          <label className="grid gap-1">Resolution decision
            <select className={control} required value={decision} disabled={saving} onChange={event => setDecision(event.target.value as Party | '')}>
              <option value="">Select a decision</option>
              <option value="driver">Favour Driver · cancel job</option>
              <option value="mechanic">Favour Mechanic · complete job</option>
            </select>
          </label>
          <label className="grid gap-1">Resolution explanation
            <textarea className={control} required rows={3} minLength={3} maxLength={500} value={explanation} disabled={saving}
              onChange={event => setExplanation(event.target.value)} />
          </label>
        </>}
        <button className={control} disabled={saving || !data.job || data.status === 'under_review' &&
          (!decision || explanation.trim().length < 3 || /[<>\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(explanation))}>
          {saving ? 'Saving…' : data.status === 'open' ? 'Start review' : 'Resolve dispute'}
        </button>
        <p className="text-sm text-slate-400">Payments and refunds are handled outside OnRaasta.</p>
      </form>}
      <h3 className="font-semibold">Admin audit history</h3>
      {data.audit.length ? <ol className="space-y-2 text-sm">{data.audit.map(entry => <li key={entry.id} className="break-words">
        {labels[entry.previous.disputeStatus]} → {labels[entry.next.disputeStatus]} · {formatDate(entry.at)}<br />
        Admin {entry.adminId} · {entry.reason}
      </li>)}</ol> : <p className="text-sm text-slate-400">No Admin actions recorded.</p>}
    </>}
  </section>;
}

export default function Disputes() {
  const [status, setStatus] = useState('');
  const [page, setPage] = useState(1);
  const [revision, refresh] = useState(0);
  const [selected, setSelected] = useState('');
  const [data, setData] = useState<Listing<DisputeRow> | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    const request = new AbortController();
    setData(null); setError('');
    const query = new URLSearchParams({ page: String(page), limit: '20' });
    if (status) query.set('status', status);
    adminRequest<Listing<DisputeRow>>(`/disputes?${query}`, { signal: request.signal })
      .then(result => { if (!request.signal.aborted) setData(result); })
      .catch(cause => { if (!request.signal.aborted) setError(message(cause)); });
    return () => request.abort();
  }, [status, page, revision]);

  return <div className="space-y-5">
    <h1 className="admin-page-title break-words">Disputes</h1>
    <div className="flex flex-wrap items-end gap-3">
      <label className="grid gap-1">Dispute status<select value={status} className={control}
        onChange={event => { setStatus(event.target.value); setPage(1); }}>
        <option value="">All statuses</option>
        {Object.entries(labels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
      </select></label>
      <button className={control} onClick={() => refresh(old => old + 1)}>Refresh list</button>
    </div>
    <div className="grid gap-4 xl:grid-cols-2">
      <section className={`${card} space-y-3`} aria-label="Dispute list">
        {error && <p role="alert" className="text-red-300">{error}</p>}
        {!data && !error && <p role="status">Loading disputes…</p>}
        {data && !data.data.length && <p>No disputes on this page.</p>}
        {data && <ul className="space-y-2">{data.data.map(row => <li key={row.id}>
          <button type="button" aria-pressed={selected === row.id} onClick={() => setSelected(row.id)}
            className={`${control} w-full break-words text-left aria-pressed:border-sky-400`}>
            <strong>{row.reason}</strong> · {labels[row.status]}<br />
            <span className="text-sm text-slate-400">Job {row.jobId} · {formatDate(row.createdAt)}</span>
          </button>
        </li>)}</ul>}
        <div className="flex flex-wrap items-center gap-2">
          <button className={control} disabled={page === 1} onClick={() => setPage(old => old - 1)}>Previous</button>
          <span>Page {page}{data && ` · ${data.pagination.total} disputes`}</span>
          <button className={control} disabled={!data?.pagination.hasMore || page >= 200} onClick={() => setPage(old => old + 1)}>Next</button>
        </div>
      </section>
      {selected ? <CaseDetail id={selected} key={selected} changed={() => refresh(old => old + 1)} /> :
        <p className={card}>Select a dispute to view its details.</p>}
    </div>
  </div>;
}
