'use client';

import { useEffect, useState } from 'react';
import { Bar, BarChart, CartesianGrid, Line, LineChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import { adminRequest } from '../../lib/admin-api';
import { formatMinor } from '../../lib/admin-format';
import type { BookedAmounts } from '../../lib/types';

type Summary = BookedAmounts & { months: (BookedAmounts & { month: string })[]; moreMonths: boolean };
type Activity = { from: string; through: string; days: { day: string; jobs: number }[]; repairStarts: number[][] };
const card = 'rounded-xl border border-brand-border bg-brand-surface p-4';
const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const safePaisa = (value: string) => {
  const amount = Number(value);
  return Number.isSafeInteger(amount) && amount >= 0 ? amount : null;
};

export default function Analytics() {
  const [summary, setSummary] = useState<Summary | null>(null);
  const [revision, refresh] = useState(0);
  const [error, setError] = useState('');
  const [activity, setActivity] = useState<Activity | null>(null);
  const [activityError, setActivityError] = useState('');

  useEffect(() => {
    const request = new AbortController();
    setSummary(null); setError('');
    setActivity(null); setActivityError('');
    adminRequest<{ data: { bookedTotals: Summary } }>('/stats', { signal: request.signal })
      .then(result => { if (!request.signal.aborted) setSummary(result.data.bookedTotals); })
      .catch(cause => { if (!request.signal.aborted) setError(cause instanceof Error ? cause.message : 'Unable to load booked amounts.'); });
    adminRequest<{ data: Activity }>('/activity', { signal: request.signal })
      .then(result => { if (!request.signal.aborted) setActivity(result.data); })
      .catch(cause => { if (!request.signal.aborted) setActivityError(cause instanceof Error ? cause.message : 'Unable to load activity.'); });
    return () => request.abort();
  }, [revision]);

  const grossTrend = summary?.months.slice().reverse().map(month => ({
    month: month.month, gross: safePaisa(month.grossMinor),
  })) ?? [];
  const maxStarts = Math.max(1, ...(activity?.repairStarts.flat() ?? []));
  return <div className="space-y-5">
    <header><h1 className="admin-page-title break-words">Operations and financial analytics</h1>
      <p className="text-slate-400">Completed-job accounting in PKR. Payments are unverified because this system does not record settlement.</p></header>
    <button onClick={() => refresh(value => value + 1)} className="rounded-lg bg-brand-primary px-4 py-2">Refresh</button>
    {activityError && <p role="alert" className="text-red-300">{activityError}</p>}
    {!activity && !activityError && <p role="status">Loading activity…</p>}
    {activity && <>
      <section className={card}>
        <h2 className="font-semibold">Jobs created per day (UTC)</h2>
        <p className="text-sm text-slate-400">{activity.from.slice(0, 10)} to {activity.through.slice(0, 10)}</p>
        <div className="h-56" aria-label="Daily job creation chart">
          <ResponsiveContainer><BarChart data={activity.days}>
            <CartesianGrid stroke="#1E3A5F" /><XAxis dataKey="day" minTickGap={28} tickFormatter={value => String(value).slice(5)} />
            <YAxis allowDecimals={false} /><Tooltip /><Bar dataKey="jobs" fill="#60A5FA" isAnimationActive={false} />
          </BarChart></ResponsiveContainer>
        </div>
      </section>
      <section className={`${card} admin-table-wrapper`}>
        <h2 className="font-semibold">Mechanic activity heatmap (UTC)</h2>
        <p className="mb-2 text-sm text-slate-400">Recorded repair starts by weekday and hour over the last 30 calendar days.</p>
        <table className="w-full text-center text-xs">
          <thead><tr><th scope="col">Day</th>{Array.from({ length: 24 }, (_, hour) => <th scope="col" key={hour}>{hour}</th>)}</tr></thead>
          <tbody>{activity.repairStarts.map((hours, day) => <tr key={weekdays[day]}>
            <th scope="row" className="p-1">{weekdays[day]}</th>
            {hours.map((count, hour) => <td key={hour} className="p-1" style={{
              backgroundColor: count ? `rgba(37,99,235,${0.25 + 0.65 * count / maxStarts})` : undefined,
            }}>{count}</td>)}
          </tr>)}</tbody>
        </table>
      </section>
    </>}
    {error && <p role="alert" className="text-red-300">{error}</p>}
    {!summary && !error && <p role="status">Loading booked amounts…</p>}
    {summary && <>
      <div className="grid gap-3 md:grid-cols-3">
        {([['Gross booked', 'grossMinor'], ['Booked commission (15%)', 'commissionMinor'], ['Mechanic net', 'netMinor']] as const).map(([label, key]) =>
          <div className={card} key={key}><p className="text-slate-400">{label}</p><p className="text-xl font-semibold">{formatMinor(summary[key])}</p></div>)}
      </div>
      <p>{summary.completedJobs} completed · {summary.pricedJobs} with valid accounting · {summary.unpricedJobs} excluded from booked totals</p>
      {grossTrend.some(point => point.gross != null) && <section className={card}>
        <h2 className="font-semibold">Gross booked trend (PKR)</h2>
        <div className="h-56" aria-label="Monthly gross booked chart">
          <ResponsiveContainer><LineChart data={grossTrend}>
            <CartesianGrid stroke="#1E3A5F" /><XAxis dataKey="month" />
            <YAxis tickFormatter={value => Math.round(Number(value) / 100).toLocaleString('en-PK')} />
            <Tooltip formatter={value => formatMinor(typeof value === 'number' ? value : null)} />
            <Line dataKey="gross" name="Gross booked" stroke="#60A5FA" isAnimationActive={false} />
          </LineChart></ResponsiveContainer>
        </div>
      </section>}
      <section className={`${card} admin-table-wrapper`}>
        <h2 className="font-semibold mb-2">Monthly booked amounts (UTC)</h2>
        <p className="text-sm text-slate-400 mb-3">Undated completions are counted in the overall figures only.{summary.moreMonths ? ' Latest 24 recorded months shown.' : ''}</p>
        {summary.months.length ? <table className="w-full text-left text-sm">
          <thead><tr>{['Month', 'Completed', 'Excluded', 'Gross booked', 'Commission', 'Mechanic net'].map(label => <th scope="col" className="pr-4 pb-3" key={label}>{label}</th>)}</tr></thead>
          <tbody>{summary.months.map(month => <tr className="border-t border-brand-border" key={month.month}>
            <td className="py-3 pr-4">{month.month}</td><td>{month.completedJobs}</td><td>{month.unpricedJobs}</td>
            <td>{formatMinor(month.grossMinor)}</td><td>{formatMinor(month.commissionMinor)}</td><td>{formatMinor(month.netMinor)}</td>
          </tr>)}</tbody>
        </table> : <p>No dated completions recorded.</p>}
      </section>
    </>}
  </div>;
}
