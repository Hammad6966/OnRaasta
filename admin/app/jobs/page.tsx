'use client';

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { adminRequest } from '../../lib/admin-api';
import { formatDate } from '../../lib/admin-format';
import type { JobRow, Listing } from '../../lib/types';
import { AdminStatus } from '../components/admin-status';

const statuses = ['active', 'pending', 'bidding', 'accepted', 'en_route', 'arrived', 'in_progress', 'disputed', 'completed', 'cancelled'];
const control = 'rounded-lg bg-brand-surfaceVariant border border-brand-border px-3 py-2 disabled:opacity-50';

export default function Jobs() {
  const [filters, setFilters] = useState({ id: '', status: '', from: '', to: '' });
  const [query, setQuery] = useState('');
  const [page, setPage] = useState(1);
  const [revision, refresh] = useState(0);
  const [data, setData] = useState<Listing<JobRow> | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    const request = new AbortController();
    setData(null); setError('');
    const params = new URLSearchParams(query);
    params.set('page', String(page));
    adminRequest<Listing<JobRow>>(`/jobs?${params}`, { signal: request.signal })
      .then(result => { if (!request.signal.aborted) setData(result); })
      .catch(cause => { if (!request.signal.aborted) setError(cause instanceof Error ? cause.message : 'Unable to load jobs.'); });
    return () => request.abort();
  }, [page, query, revision]);

  return <div className="space-y-5">
    <div><h1 className="admin-page-title break-words">Service Jobs</h1><p className="text-slate-400">Inspect requests, assignments and bid records.</p></div>
    <form className="admin-panel flex flex-wrap items-end gap-3 p-4" onSubmit={event => {
      event.preventDefault();
      const params = new URLSearchParams(Object.entries(filters).map(([key, value]) => [key, value.trim()]).filter(([, value]) => value));
      setPage(1); setQuery(params.toString()); refresh(value => value + 1);
    }}>
      <label className="grid gap-1">Job ID<input value={filters.id} onChange={e => setFilters({ ...filters, id: e.target.value })} pattern="[0-9a-fA-F]{24}" className={control} /></label>
      <label className="grid gap-1">Status<select value={filters.status} onChange={e => setFilters({ ...filters, status: e.target.value })} className={control}>
        <option value="">All statuses</option>{statuses.map(status => <option key={status} value={status}>{status.replace(/_/g, ' ')}</option>)}
      </select></label>
      <label className="grid gap-1">Created from (UTC)<input type="date" value={filters.from} onChange={e => setFilters({ ...filters, from: e.target.value })} className={control} /></label>
      <label className="grid gap-1">Created through (UTC)<input type="date" value={filters.to} onChange={e => setFilters({ ...filters, to: e.target.value })} className={control} /></label>
      <button className="rounded-lg bg-brand-primary px-4 py-2">Apply filters</button>
    </form>
    {error && <p role="alert" className="text-red-300">{error} <button className="underline" onClick={() => refresh(value => value + 1)}>Retry</button></p>}
    {!data && !error && <p role="status">Loading jobs…</p>}
    {data && (data.data.length === 0 ? <p>No jobs match these filters.</p> : <div className="admin-table-wrapper rounded-xl border border-brand-border bg-brand-surface p-4">
      <table className="w-full text-sm text-left">
        <thead><tr className="text-slate-400">{['Job ID', 'Driver', 'Assigned mechanic', 'Status', 'Fault', 'Created'].map(label => <th className="pr-4 pb-3" key={label} scope="col">{label}</th>)}</tr></thead>
        <tbody>{data.data.map(job => <tr key={job._id} className="border-t border-brand-border">
          <td className="py-3 pr-4 font-mono"><Link className="text-blue-200 underline" href={`/jobs/${job._id}`}>{job._id}</Link></td>
          <td className="pr-4">{job.driver?.name ?? 'Unavailable'}</td>
          <td className="pr-4">{job.mechanic ? job.mechanic.name ?? 'Unavailable' : 'Unassigned'}</td>
          <td className="pr-4"><AdminStatus status={job.status} /></td>
          <td className="pr-4">{job.fault?.replace(/_/g, ' ') ?? 'Unclassified'}</td>
          <td>{formatDate(job.createdAt)}</td>
        </tr>)}</tbody>
      </table>
    </div>)}
    {data && <div className="flex flex-wrap items-center gap-3">
      <button className={control} disabled={page <= 1} onClick={() => setPage(value => value - 1)}>Previous</button>
      <span>Page {data.pagination.page} · {data.pagination.total} jobs</span>
      <button className={control} disabled={!data.pagination.hasMore || page >= 200} onClick={() => setPage(value => value + 1)}>Next</button>
    </div>}
  </div>;
}
