'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { io } from 'socket.io-client';
import { ADMIN_API, adminRequest, browserClient } from '../../lib/admin-api';

type AlertStatus = 'active' | 'cancelled' | 'resolved';
type Alert = {
  _id: string;
  userId: string;
  driver: { name: string; phone?: string } | null;
  status: AlertStatus;
  locationUnavailable: boolean;
  location: { lat: number; lng: number; observedAt: string; accuracy?: number } | null;
  jobId: string | null;
  createdAt: string;
  resolvedAt: string | null;
};

const formatTime = (value: string) => new Date(value).toLocaleString();

function locationUrl(alert: Alert) {
  const point = alert.location;
  if (alert.locationUnavailable || !point || !Number.isFinite(point.lat) || !Number.isFinite(point.lng) ||
      Math.abs(point.lat) > 90 || Math.abs(point.lng) > 180 || (point.lat === 0 && point.lng === 0)) return null;
  const query = new URLSearchParams({ api: '1', query: `${point.lat},${point.lng}` });
  return `https://www.google.com/maps/search/?${query}`;
}

export default function SosPage() {
  const [status, setStatus] = useState<AlertStatus | 'all'>('active');
  const [rows, setRows] = useState<Alert[]>([]);
  const [nextBefore, setNextBefore] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [detailError, setDetailError] = useState('');
  const [loading, setLoading] = useState(true);
  const [live, setLive] = useState(false);
  const [selected, setSelected] = useState<Alert | null>(null);
  const [opening, setOpening] = useState(false);
  const [reason, setReason] = useState('');
  const [resolving, setResolving] = useState(false);
  const listRequest = useRef<AbortController | null>(null);
  const detailRequest = useRef<AbortController | null>(null);

  const load = useCallback(async (before?: string, quiet = false) => {
    listRequest.current?.abort();
    const controller = new AbortController();
    listRequest.current = controller;
    if (!quiet) setLoading(true);
    try {
      const query = new URLSearchParams({ limit: '20' });
      if (status !== 'all') query.set('status', status);
      if (before) query.set('before', before);
      const result = await adminRequest<{ data: Alert[]; nextBefore: string | null }>(
        `/sos?${query}`, { signal: controller.signal });
      if (controller.signal.aborted) return;
      setRows(previous => before ? [...previous, ...result.data] : result.data);
      setNextBefore(result.nextBefore);
      setError('');
    } catch (cause) {
      if (!controller.signal.aborted) {
        setRows([]);
        setNextBefore(null);
        setError(cause instanceof Error ? cause.message : 'Unable to load SOS alerts.');
      }
    } finally {
      if (!controller.signal.aborted) setLoading(false);
    }
  }, [status]);

  const detail = useCallback(async (id: string) => {
    detailRequest.current?.abort();
    const controller = new AbortController();
    detailRequest.current = controller;
    setOpening(true);
    setDetailError('');
    try {
      const result = await adminRequest<{ data: Alert }>(`/sos/${id}`, { signal: controller.signal });
      if (!controller.signal.aborted) setSelected(result.data);
    } catch (cause) {
      if (!controller.signal.aborted) {
        setSelected(null);
        setDetailError(cause instanceof Error ? cause.message : 'Unable to load alert details.');
      }
    } finally {
      if (!controller.signal.aborted) setOpening(false);
    }
  }, []);

  useEffect(() => {
    void load();
    const token = browserClient().token();
    if (!token) return;
    const socket = io(`${new URL(ADMIN_API, window.location.href).origin}/admin`, {
      auth: { token }, transports: ['websocket'],
    });
    let debounce: ReturnType<typeof setTimeout> | undefined;
    const invalidate = () => {
      clearTimeout(debounce);
      debounce = setTimeout(() => void load(undefined, true), 300);
    };
    socket.on('connect', () => { setLive(true); invalidate(); });
    socket.on('disconnect', () => setLive(false));
    socket.on('connect_error', () => setLive(false));
    socket.on('sos:changed', invalidate);
    const fallback = setInterval(() => {
      if (!document.hidden && !socket.connected) void load(undefined, true);
    }, 30000);
    return () => {
      clearTimeout(debounce);
      clearInterval(fallback);
      socket.removeAllListeners();
      socket.disconnect();
      listRequest.current?.abort();
    };
  }, [load]);

  useEffect(() => () => detailRequest.current?.abort(), []);

  const selectedId = selected?._id;
  const selectedActive = selected?.status === 'active';
  useEffect(() => {
    if (!selectedId || !selectedActive) return;
    const updated = rows.find(row => row._id === selectedId);
    if (updated && updated.status !== 'active') {
      setSelected(updated);
    } else if (!loading && !updated && status === 'active') {
      void detail(selectedId);
    }
  }, [rows, status, loading, selectedId, selectedActive, detail]);

  async function resolveAlert() {
    if (!selected || selected.status !== 'active' || resolving || reason.trim().length < 3) return;
    setResolving(true);
    setDetailError('');
    try {
      const { data } = await adminRequest<{ data: Pick<Alert, 'status' | 'resolvedAt'> }>(
        `/sos/${selected._id}/resolve`, { method: 'PATCH', body: JSON.stringify({ reason: reason.trim() }) });
      setSelected({ ...selected, ...data });
      setReason('');
      await load();
    } catch (cause) {
      setDetailError(cause instanceof Error ? cause.message : 'Unable to resolve SOS.');
      await load();
    } finally {
      setResolving(false);
    }
  }

  return (
    <div className="mx-auto max-w-6xl space-y-5 text-slate-100">
      <header className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold">SOS Alerts</h1>
          <p className="mt-1 text-sm text-slate-400">
            Review alerts recorded by OnRaasta. Public emergency dispatch is handled separately.
          </p>
        </div>
        <span className="text-sm text-slate-400">{live ? 'Live updates connected' : 'Refresh available'}</span>
      </header>
      <div className="flex flex-wrap gap-3">
        <select aria-label="Filter SOS status" value={status}
          onChange={event => { setRows([]); setLoading(true); setStatus(event.target.value as AlertStatus | 'all'); }}
          className="rounded-lg border border-slate-700 bg-[#0F2040] px-3 py-2">
          <option value="active">Active</option><option value="all">All alerts</option>
          <option value="resolved">Resolved</option><option value="cancelled">Cancelled</option>
        </select>
        <button onClick={() => void load()} disabled={loading}
          className="rounded-lg border border-slate-600 px-4 py-2 disabled:opacity-50">Refresh</button>
      </div>
      {error && <p role="alert" className="text-red-300">{error}</p>}
      {loading && <p role="status">Loading SOS alerts…</p>}
      {!loading && !error && rows.length === 0 && <p>No matching alerts.</p>}
      <div className="grid gap-3">
        {rows.map(alert => {
          const maps = locationUrl(alert);
          return (
            <article key={alert._id} className="rounded-xl border border-[#1E3A5F] bg-[#0F2040] p-4">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div>
                  <h2 className="font-semibold">{alert.driver?.name || 'Driver account unavailable'}</h2>
                  <p className="text-sm text-slate-400">{formatTime(alert.createdAt)} · {alert.status}</p>
                  <p className="text-sm">{alert.jobId ? `Job ${alert.jobId}` : 'No job linked'}</p>
                  <p className="text-sm">{maps && alert.location
                    ? `GPS observed ${formatTime(alert.location.observedAt)}` : 'Location unavailable'}</p>
                </div>
                <div className="flex flex-wrap gap-3 text-sm text-blue-200">
                  {maps && <a href={maps} target="_blank" rel="noopener noreferrer">Open location in Maps</a>}
                  <button disabled={opening || resolving} onClick={() => { setReason(''); void detail(alert._id); }}>
                    View details
                  </button>
                </div>
              </div>
            </article>
          );
        })}
      </div>
      {nextBefore && <button disabled={loading} onClick={() => void load(nextBefore)}
        className="rounded-lg border border-slate-600 px-4 py-2">Load older alerts</button>}
      {opening && <p role="status">Loading alert details…</p>}
      {detailError && <p role="alert" className="text-red-300">{detailError}</p>}
      {selected && <section className="space-y-3 rounded-xl border border-[#1E3A5F] bg-[#0F2040] p-5">
        <div className="flex justify-between">
          <h2 className="font-semibold">SOS details</h2>
          <button onClick={() => { detailRequest.current?.abort(); setOpening(false); setSelected(null); setDetailError(''); }}
            disabled={resolving}>Close details</button>
        </div>
        <p>{selected.driver?.name || 'Driver account unavailable'} · {selected.status}</p>
        {selected.driver?.phone && <p>Account phone {selected.driver.phone}</p>}
        <p>Recorded {formatTime(selected.createdAt)}</p>
        {selected.resolvedAt && <p>Closed {formatTime(selected.resolvedAt)}</p>}
        <p>{selected.jobId ? `Job ${selected.jobId}` : 'No job linked'}</p>
        {!selected.locationUnavailable && selected.location && (
          <p>GPS point {selected.location.lat.toFixed(5)}, {selected.location.lng.toFixed(5)}
            {selected.location.accuracy != null && ` · ±${Math.round(selected.location.accuracy)} m`}
          </p>
        )}
        {locationUrl(selected) ? <a className="text-blue-200" href={locationUrl(selected)!}
          target="_blank" rel="noopener noreferrer">Open location in Maps</a> : <p>Location unavailable</p>}
        {selected.status === 'active' && <form onSubmit={event => { event.preventDefault(); void resolveAlert(); }}
          className="space-y-3">
          <label className="block">Resolution reason
            <textarea value={reason} onChange={event => setReason(event.target.value)} maxLength={500} required
              className="mt-2 block w-full rounded-lg border border-slate-600 bg-[#050A14] p-3" />
          </label>
          <button disabled={resolving || reason.trim().length < 3}
            className="rounded-lg bg-blue-700 px-4 py-2 disabled:opacity-50">
            {resolving ? 'Resolving…' : 'Resolve alert'}
          </button>
        </form>}
      </section>}
    </div>
  );
}
