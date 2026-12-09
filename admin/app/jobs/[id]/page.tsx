'use client';

import Link from 'next/link';
import { AdminStatus } from '../../components/admin-status';
import Image from 'next/image';
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { adminBlob, adminRequest } from '../../../lib/admin-api';
import { formatDate, formatMinor } from '../../../lib/admin-format';
import type { JobDetail, JobPrice } from '../../../lib/types';

const card = 'rounded-xl border border-brand-border bg-brand-surface p-4';
const milestones = { enRouteAt: 'En route', arrivedAt: 'Arrived', startedAt: 'Started', completedAt: 'Completed', cancelledAt: 'Cancelled', statusChangedAt: 'Last status change' };
function price(value: JobPrice | null) {
  return value ? `${formatMinor(value.totalMinor)} (labour ${formatMinor(value.labourMinor)}, parts ${formatMinor(value.partsMinor)})` : 'Unavailable';
}

function JobFiles({ id, completed }: { id: string; completed: boolean }) {
  const [photos, setPhotos] = useState<{ id: string; slot: number }[] | null>(null);
  const [preview, setPreview] = useState<Blob | null>(null);
  const [url, setUrl] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const base = `/jobs/${encodeURIComponent(id)}`;

  useEffect(() => {
    if (!preview) { setUrl(''); return; }
    const objectUrl = URL.createObjectURL(preview);
    setUrl(objectUrl);
    return () => URL.revokeObjectURL(objectUrl);
  }, [preview]);

  async function run(work: () => Promise<void>) {
    setBusy(true); setError('');
    try { await work(); }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Unable to load the job file.'); }
    finally { setBusy(false); }
  }

  return <section className={`${card} space-y-3`} aria-label="Job files">
    <h2 className="font-semibold">Job files</h2>
    {error && <p role="alert" className="text-red-300">{error}</p>}
    {busy && <p role="status">Loading job files…</p>}
    <div className="flex flex-wrap gap-3">
      <button className="underline disabled:opacity-50" disabled={busy} onClick={() => void run(async () => {
        setPreview(null);
        const result = await adminRequest<{ data: { id: string; slot: number }[] }>(`${base}/photos`);
        setPhotos(result.data);
      })}>{photos ? 'Refresh photos' : 'Load breakdown photos'}</button>
      {completed && <button className="underline disabled:opacity-50" disabled={busy} onClick={() => void run(async () => {
        const pdf = await adminBlob(`${base}/receipt`);
        if (pdf.type !== 'application/pdf') throw new Error('Invalid receipt response');
        const link = document.createElement('a');
        const download = URL.createObjectURL(pdf);
        link.href = download; link.download = `onraasta-receipt-${id}.pdf`;
        link.click();
        window.setTimeout(() => URL.revokeObjectURL(download), 1000);
      })}>Download service receipt</button>}
    </div>
    {photos?.length === 0 && <p>No current photos for this job.</p>}
    {photos && <ul className="flex flex-wrap gap-3">{photos.map(photo => <li key={photo.id}>
      <button className="underline disabled:opacity-50" disabled={busy} onClick={() => void run(async () => {
        setPreview(null);
        const image = await adminBlob(`${base}/photos/${encodeURIComponent(photo.id)}`);
        if (image.type !== 'image/jpeg') throw new Error('Invalid photo response');
        setPreview(image);
      })}>View photo {photo.slot + 1}</button>
    </li>)}</ul>}
    {url && <div><Image src={url} alt="Selected authenticated breakdown photo" width={480} height={320}
      className="h-auto max-w-full rounded-lg" unoptimized />
      <button className="underline" onClick={() => setPreview(null)}>Close photo</button></div>}
  </section>;
}

function ReviewModeration({ id, flagged, changed }: { id: string; flagged: boolean; changed: () => void }) {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  return <form className="mt-3 space-y-2" onSubmit={async event => {
    event.preventDefault();
    const next = !flagged;
    if (busy || reason.trim().length < 3 || !window.confirm(next ? 'Hide this review comment from the mechanic profile?' : 'Restore this review comment to the mechanic profile?')) return;
    setBusy(true); setError('');
    try {
      await adminRequest(`/jobs/${encodeURIComponent(id)}/review-flag`, {
        method: 'PATCH', body: JSON.stringify({ flagged: next, reason: reason.trim() }),
      });
      setReason(''); changed();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Could not record the moderation decision.');
    } finally { setBusy(false); }
  }}>
    <p className="text-sm text-slate-400">{flagged ? 'Comment hidden from the mechanic profile.' : 'Comment visible on the mechanic profile.'}</p>
    <label className="block">Moderation reason
      <input className="mt-1 block w-full rounded bg-slate-900 p-2" required minLength={3} maxLength={500}
        disabled={busy} value={reason} onChange={event => setReason(event.target.value)} />
    </label>
    <button className="underline disabled:opacity-50" disabled={busy || reason.trim().length < 3}>
      {flagged ? 'Restore comment' : 'Flag comment'}
    </button>
    {error && <p role="alert" className="text-red-300">{error}</p>}
  </form>;
}

export default function JobDetails() {
  const { id } = useParams<{ id: string }>();
  const [page, setPage] = useState(1);
  const [revision, refresh] = useState(0);
  const [job, setJob] = useState<JobDetail | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    const request = new AbortController();
    setJob(null); setError('');
    adminRequest<{ data: JobDetail }>(`/jobs/${encodeURIComponent(id)}?page=${page}`, { signal: request.signal })
      .then(result => { if (!request.signal.aborted) setJob(result.data); })
      .catch(cause => { if (!request.signal.aborted) setError(cause instanceof Error ? cause.message : 'Unable to load this job.'); });
    return () => request.abort();
  }, [id, page, revision]);

  return <div className="space-y-5">
    <Link className="text-blue-200 underline" href="/jobs">Back to jobs</Link>
    <h1 className="admin-page-title break-words">Job {id}</h1>
    {error && <p role="alert" className="text-red-300">{error} <button className="underline" onClick={() => refresh(value => value + 1)}>Retry</button></p>}
    {!job && !error && <p role="status">Loading job…</p>}
    {job && <>
      <div className="grid gap-4 xl:grid-cols-2">
        <section className={card}>
          <h2 className="font-semibold mb-3">Service request</h2>
          <div className="flex items-center gap-2">Status <AdminStatus status={job.status} /></div>
          <p>Driver: {job.driver?.name ?? 'Unavailable'}</p>
          <p>Assigned mechanic: {job.mechanic ? job.mechanic.name ?? 'Unavailable' : 'Unassigned'}</p>
          <p>Fault: {job.fault?.replace(/_/g, ' ') ?? 'Unclassified'}</p>
          <p>Service address: {job.address ?? 'Unavailable'}</p>
          <p className="mt-2 whitespace-pre-wrap break-words">{job.description ?? 'No description recorded.'}</p>
          {job.disputeId && <Link href="/disputes" className="mt-2 inline-block text-blue-200 underline">Open dispute queue</Link>}
        </section>
        <section className={card}>
          <h2 className="font-semibold mb-3">Pricing and payment</h2>
          <p>Saved indicative estimate: {job.estimate ? `${formatMinor(job.estimate.minPkr * 100)} – ${formatMinor(job.estimate.maxPkr * 100)}` : 'Unavailable'}</p>
          <p>Agreed bid: {price(job.agreed)}</p>
          <p>Booked amount: {price(job.booked)}</p>
          <p>Booked commission: {formatMinor(job.booked?.commissionMinor)}</p>
          <p>Mechanic net: {formatMinor(job.booked?.netMinor)}</p>
          <p className="mt-2 text-slate-400">Payment status: Unverified. This system does not record payments.</p>
        </section>
        <section className={card}>
          <h2 className="font-semibold mb-3">Lifecycle</h2>
          <p>Created: {formatDate(job.createdAt)}</p>
          {Object.entries(milestones).map(([key, label]) => job.milestones[key] && <p key={key}>{label}: {formatDate(job.milestones[key])}</p>)}
          {job.status === 'cancelled' && <p className="mt-2 break-words">{job.disputeId
            ? 'Cancelled by a dispute decision. See the dispute queue for the explanation.'
            : job.cancellation
            ? `Administrative reason: ${job.cancellation.reason} · Admin ${job.cancellation.adminId}`
            : 'No administrative cancellation reason recorded.'}</p>}
        </section>
        {job.status === 'completed' && <section className={card}>
          <h2 className="font-semibold mb-3">Driver review</h2>
          {job.review ? <><p>{job.review.stars} / 5 · {formatDate(job.review.createdAt)}</p>
            {job.review.tags?.length ? <p>{job.review.tags.join(', ')}</p> : null}
            {job.review.comment && <p className="whitespace-pre-wrap break-words">{job.review.comment}</p>}
            {job.review.comment?.trim() && <ReviewModeration key={job._id} id={job._id} flagged={job.review.isFlagged === true}
              changed={() => refresh(value => value + 1)} />}
          </> : <p>No review recorded.</p>}
        </section>}
      </div>
      <JobFiles key={job._id} id={job._id} completed={job.status === 'completed'} />
      <section className={card}>
        <h2 className="font-semibold mb-3">Bids</h2>
        {job.bids.length ? <ul className="divide-y divide-[#1E3A5F]">{job.bids.map(bid => <li key={bid._id} className="py-3">
          <p>{bid.mechanic?.name ?? 'Mechanic unavailable'} · {bid.status}{bid._id === job.acceptedBidId && ' · Selected bid'}</p>
          <p>{price(bid.price)}{bid.etaMinutes != null && ` · Mechanic ETA: ${bid.etaMinutes} min`}</p>
          {bid.estimatedBookingAt && <p>Estimated booking time: {formatDate(bid.estimatedBookingAt)}</p>}
          <p className="text-sm text-slate-400 break-all">{bid._id} · {formatDate(bid.createdAt)}</p>
        </li>)}</ul> : <p>No bids on this page.</p>}
        <div className="mt-3 flex flex-wrap gap-4">
          <button className="underline disabled:opacity-50" disabled={page <= 1} onClick={() => setPage(value => value - 1)}>Previous bids</button>
          <span>Page {job.bidPagination.page} · {job.bidPagination.total} bids</span>
          <button className="underline disabled:opacity-50" disabled={!job.bidPagination.hasMore || page >= 200} onClick={() => setPage(value => value + 1)}>Next bids</button>
        </div>
      </section>
    </>}
  </div>;
}
