'use client';

import { useEffect, useState, useCallback, useRef } from 'react';
import Link from 'next/link';
import {
  Users,
  Wrench,
  Car,
  Shield,
  TrendingUp,
  Clock,
  Siren,
} from 'lucide-react';
import {
  LineChart,
  Line,
  XAxis,
  YAxis,
  Tooltip,
  ResponsiveContainer,
  PieChart,
  Pie,
  Cell,
  Legend,
} from 'recharts';

import { adminRequest } from '../lib/admin-api';
import { formatMinor } from '../lib/admin-format';
import { useAdminSos } from '../lib/use-admin-sos';
import type { BookedAmounts } from '../lib/types';
import { AdminStatus } from './components/admin-status';

// ── Types ─────────────────────────────────────────────────────────────────────

interface Stats {
  totalUsers: number;
  totalMechanics: number;
  activeJobs: number;
  pendingVerifications: number;
  totalRevenue: number;
  newUsersToday: number;
  bookedTotals: BookedAmounts;
  registeredMechanics?: number;
  pendingDocuments?: number;
  activeSos?: number;
  onlineMechanics?: number;
  activeDisputes?: number;
  reviews?: { count: number; average: number | null };
  jobsByStatus?: Record<string, number>;
}

interface ChartPoint { day: string; jobs: number }
interface FaultPoint  { name: string; value: number }

interface RecentJob {
  _id: string;
  jobId: string;
  user: string;
  status: string;
  fault: string;
  amount: number | null;
  createdAt: string;
}

// ── KPI Card ──────────────────────────────────────────────────────────────────

function KpiCard({
  label, value, trend, detail, icon, iconColor,
}: {
  label: string;
  value: string | number;
  trend?: string;
  detail?: string;
  icon: React.ReactNode;
  iconColor: string;
}) {
  return (
    <div className="admin-panel p-4 sm:p-5">
      <div className="mb-3 flex min-h-10 items-center gap-3">
        <span aria-hidden="true" className="grid size-10 shrink-0 place-items-center rounded-lg"
          style={{ backgroundColor: `${iconColor}22`, color: iconColor }}>{icon}</span>
        <p className="min-w-0 text-sm font-medium text-brand-textSecondary">{label}</p>
      </div>
      <p className="break-words text-2xl font-bold tabular-nums text-brand-textPrimary sm:text-3xl">
        {value}
      </p>
      {trend && (
        <p className="text-brand-success text-xs mt-2 flex items-center gap-1">
          <TrendingUp size={12} /> {trend}
        </p>
      )}
      {detail && <p className="mt-2 text-xs text-brand-textSecondary">{detail}</p>}
    </div>
  );
}

// ── Status badge ──────────────────────────────────────────────────────────────

const FAULT_COLORS = ['#2563EB', '#F97316', '#22C55E', '#EF4444', '#F59E0B', '#94A3B8'];

// ── Main ──────────────────────────────────────────────────────────────────────

export default function DashboardPage() {
  const generation = useRef(0);
  const [error, setError] = useState('');
  const [stats,      setStats]      = useState<Stats | null>(null);
  const [jobsChart,  setJobsChart]  = useState<ChartPoint[] | null>(null);
  const [faults,     setFaults]     = useState<FaultPoint[] | null>(null);
  const [recentJobs, setRecentJobs] = useState<RecentJob[] | null>(null);
  const [loading,    setLoading]    = useState(true);
  const [sos, setSos] = useState<number | null>(null);
  const sosRequest = useRef<AbortController | null>(null);
  const refreshSos = useCallback(() => {
    sosRequest.current?.abort();
    const controller = new AbortController();
    sosRequest.current = controller;
    void adminRequest<{ data: { count: number } }>('/sos/active-count', { signal: controller.signal })
      .then(result => {
        if (!controller.signal.aborted) {
          const count = result.data.count;
          setSos(Number.isSafeInteger(count) && count >= 0 ? count : null);
        }
      })
      .catch(() => { if (!controller.signal.aborted) setSos(null); });
  }, []);
  const liveSos = useAdminSos(refreshSos);
  useEffect(() => {
    refreshSos();
    return () => sosRequest.current?.abort();
  }, [refreshSos]);

  const fetchAll = useCallback(async () => {
    const current = ++generation.current;
    const [s, j, f, r] = await Promise.allSettled([
        adminRequest<{ data: Stats }>('/stats'), adminRequest<{ data: ChartPoint[] }>('/jobs-chart'),
        adminRequest<{ data: FaultPoint[] }>('/faults-chart'), adminRequest<{ data: RecentJob[] }>('/recent-jobs'),
    ]);
    if (current !== generation.current) return;
    const failed = [s, j, f, r].some(result => result.status === 'rejected');
    setError(failed ? 'Some dashboard data could not be loaded.' : '');
    setStats(s.status === 'fulfilled' ? s.value.data : null);
    setJobsChart(j.status === 'fulfilled' ? j.value.data : null);
    setFaults(f.status === 'fulfilled' ? f.value.data : null);
    setRecentJobs(r.status === 'fulfilled' ? r.value.data : null);
    setLoading(false);
  }, []);

  useEffect(() => {
    fetchAll();
    const id = setInterval(fetchAll, 60_000);
    return () => { generation.current++; clearInterval(id); };
  }, [fetchAll]);

  if (loading) {
    return (
      <div role="status" aria-label="Loading dashboard" className="space-y-4">
        <h1 className="font-syne text-3xl font-bold">Dashboard</h1>
        <p className="text-sm text-brand-textSecondary">Loading dashboard data…</p>
        <div aria-hidden="true" className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
          {Array.from({ length: 4 }, (_, index) => <div key={index} className="admin-panel h-28 motion-safe:animate-pulse" />)}
        </div>
      </div>
    );
  }

  return (
    <div>
      {/* Header */}
      <header className="mb-5 flex flex-wrap items-end justify-between gap-3 border-b border-brand-border pb-5">
        <div><h1 className="font-syne text-3xl font-bold tracking-tight text-white sm:text-4xl">
          Dashboard
        </h1>
        <p className="mt-2 flex items-center gap-2 text-sm text-brand-textSecondary">
          <Clock size={15} aria-hidden="true" />
          Data refreshes every 60 seconds
        </p></div>
        <button type="button" className="admin-action" onClick={fetchAll}>Refresh dashboard</button>
      </header>

      {error && <p role="alert" className="admin-error mb-4">{error} <button className="underline" onClick={fetchAll}>Retry</button></p>}
      <div className={`admin-panel mb-5 flex flex-wrap items-center gap-3 px-4 py-3 ${sos && sos > 0 ? 'border-red-500/60 bg-red-950' : ''}`}>
        <Siren size={19} aria-hidden="true" className={sos && sos > 0 ? 'text-red-300' : 'text-brand-textSecondary'} />
        <Link href="/sos" className="font-semibold underline-offset-4 hover:underline" aria-live="polite">
          {sos == null ? 'SOS status unavailable' : sos === 0 ? 'No active SOS reports' : `${sos} active SOS report${sos === 1 ? '' : 's'}`}
        </Link>
        <span className="text-xs text-brand-textSecondary">{liveSos ? 'Live updates' : 'Polling fallback'}</span>
        <button onClick={refreshSos} className="admin-action sm:ml-auto">Refresh SOS</button>
      </div>
      <p className="text-brand-textSecondary mb-4">{stats ? `Completed jobs: ${stats.bookedTotals.completedJobs}; incomplete financial records excluded: ${stats.bookedTotals.unpricedJobs}` : 'Dashboard data unavailable'}</p>
      {stats && <div className="grid grid-cols-1 lg:grid-cols-2 gap-4 mb-4"><KpiCard label="Gross Booked Amount (not cash collected)" value={formatMinor(stats.bookedTotals.grossMinor)} icon={<Car size={24}/>} iconColor="#2563EB"/><KpiCard label="Booked Platform Commission (not collected)" value={formatMinor(stats.bookedTotals.commissionMinor)} icon={<Shield size={24}/>} iconColor="#F97316"/></div>}
      {/* KPI grid */}
      <div className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-4 mb-8">
        <KpiCard
          label="Registered Drivers"
          value={stats?.totalUsers ?? '—'}
          trend={stats ? `+${stats.newUsersToday} today` : undefined}
          icon={<Users size={24} />}
          iconColor="#2563EB"
        />
        <KpiCard
          label="Approved Eligible Mechanics"
          value={stats?.totalMechanics ?? '—'}
          icon={<Wrench size={24} />}
          iconColor="#F97316"
        />
        <KpiCard label="Registered Mechanics" value={stats?.registeredMechanics ?? '—'} icon={<Wrench size={24}/>} iconColor="#F97316"/>
        <KpiCard label="Online Eligible Mechanics" value={stats?.onlineMechanics ?? '—'} icon={<Users size={24}/>} iconColor="#2563EB"/>
        <KpiCard
          label="Active Jobs"
          value={stats?.activeJobs ?? '—'}
          icon={<Car size={24} />}
          iconColor="#22C55E"
        />
        <KpiCard
          label="Pending Profile Reviews"
          value={stats?.pendingVerifications ?? '—'}
          icon={<Shield size={24} />}
          iconColor="#F59E0B"
        />
        <KpiCard label="Pending Document Reviews" value={stats?.pendingDocuments ?? '—'} icon={<Shield size={24}/>} iconColor="#F59E0B"/>
        <KpiCard label="Cancelled Jobs" value={stats?.jobsByStatus?.cancelled ?? '—'} icon={<Car size={24}/>} iconColor="#F97316"/>
        <KpiCard label="Active SOS Alerts" value={sos ?? '—'} icon={<Shield size={24}/>} iconColor="#EF4444"/>
        <KpiCard label="Active Disputes" value={stats?.activeDisputes ?? '—'} icon={<Shield size={24}/>} iconColor="#F97316"/>
        <KpiCard label="Recorded Reviews" value={stats?.reviews?.count ?? '—'}
          detail={stats?.reviews?.average == null ? undefined : `${stats.reviews.average.toFixed(1)} / 5 average`}
          icon={<Users size={24}/>} iconColor="#2563EB"/>
      </div>

      {/* Charts */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6 mb-6">
        {/* Line chart */}
        <div className="bg-brand-surface rounded-2xl p-6 border border-brand-border">
          <h2
            className="text-white font-semibold mb-6"
            style={{ fontFamily: 'Syne, sans-serif' }}
          >
            Jobs This Week
          </h2>
          {jobsChart?.length ? (
            <ResponsiveContainer width="100%" height={220}>
              <LineChart data={jobsChart}>
                <XAxis
                  dataKey="day"
                  stroke="#94A3B8"
                  tick={{ fill: '#94A3B8', fontSize: 12 }}
                  axisLine={false}
                  tickLine={false}
                />
                <YAxis
                  stroke="#94A3B8"
                  tick={{ fill: '#94A3B8', fontSize: 12 }}
                  axisLine={false}
                  tickLine={false}
                  allowDecimals={false}
                />
                <Tooltip
                  contentStyle={{
                    backgroundColor: '#0D1B2E',
                    border: '1px solid #1E3A5F',
                    borderRadius: 8,
                    color: '#fff',
                    fontSize: 13,
                  }}
                  cursor={{ stroke: '#1E3A5F' }}
                />
                <Line
                  type="monotone"
                  dataKey="jobs"
                  stroke="#2563EB"
                  strokeWidth={2}
                  dot={{ fill: '#2563EB', r: 4 }}
                  activeDot={{ r: 6, fill: '#2563EB' }}
                />
              </LineChart>
            </ResponsiveContainer>
          ) : (
            <div className="flex items-center justify-center h-[220px] text-brand-textSecondary text-sm">
              {jobsChart === null ? 'Job chart unavailable' : 'No job activity recorded'}
            </div>
          )}
        </div>

        {/* Donut chart */}
        <div className="bg-brand-surface rounded-2xl p-6 border border-brand-border">
          <h2
            className="text-white font-semibold mb-4"
            style={{ fontFamily: 'Syne, sans-serif' }}
          >
            Common Faults
          </h2>
          {faults?.length ? (
            <ResponsiveContainer width="100%" height={240}>
              <PieChart>
                <Pie
                  data={faults}
                  cx="50%"
                  cy="45%"
                  innerRadius={60}
                  outerRadius={100}
                  paddingAngle={3}
                  dataKey="value"
                >
                {faults.map((fault, i) => (
                    <Cell key={fault.name} fill={FAULT_COLORS[i % FAULT_COLORS.length]} />
                  ))}
                </Pie>
                <Legend
                  iconType="circle"
                  iconSize={8}
                  formatter={(v) => (
                    <span style={{ color: '#94A3B8', fontSize: 12 }} className="capitalize">
                      {v}
                    </span>
                  )}
                />
                <Tooltip
                  contentStyle={{
                    backgroundColor: '#0D1B2E',
                    border: '1px solid #1E3A5F',
                    borderRadius: 8,
                    color: '#fff',
                    fontSize: 13,
                  }}
                />
              </PieChart>
            </ResponsiveContainer>
          ) : (
            <div className="flex items-center justify-center h-[240px] text-brand-textSecondary text-sm">
              {faults === null ? 'Fault chart unavailable' : 'No classified faults recorded'}
            </div>
          )}
        </div>
      </div>

      {/* Recent jobs table */}
      <div className="bg-brand-surface rounded-2xl p-6 border border-brand-border">
        <h2
          className="text-white font-semibold mb-5"
          style={{ fontFamily: 'Syne, sans-serif' }}
        >
          Recent Jobs
        </h2>

        {!recentJobs?.length ? (
          <p className="text-brand-textSecondary text-sm text-center py-8">{recentJobs === null ? 'Recent jobs unavailable' : 'No jobs yet'}</p>
        ) : (
          <div className="admin-table-wrapper">
            <table className="w-full text-sm">
              <thead>
                <tr>
                  {['Job ID', 'User', 'Status', 'Fault', 'Booked Amount', 'Time'].map((h) => (
                    <th
                      key={h}
                      className="text-left text-xs text-brand-textSecondary uppercase tracking-wider pb-3 pr-6 font-medium whitespace-nowrap"
                    >
                      {h}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {recentJobs.map((job) => (
                  <tr
                    key={job._id}
                    className="border-t border-brand-border hover:bg-brand-surfaceVariant transition-colors"
                  >
                    <td className="py-3 pr-6 text-brand-textSecondary font-mono text-xs">
                      <Link href={`/jobs/${job._id}`} className="text-blue-200 underline">#{job.jobId}</Link>
                    </td>
                    <td className="py-3 pr-6 text-white">{job.user}</td>
                    <td className="py-3 pr-6">
                      <AdminStatus status={job.status} />
                    </td>
                    <td className="py-3 pr-6 text-brand-textSecondary capitalize">{job.fault}</td>
                    <td className="py-3 pr-6 text-white">
                      {job.amount != null ? `PKR ${job.amount.toLocaleString()}` : '—'}
                    </td>
                    <td className="py-3 text-brand-textSecondary whitespace-nowrap flex items-center gap-1 pt-4">
                      <Clock size={12} />
                      {new Date(job.createdAt).toLocaleDateString('en-PK', {
                        month: 'short',
                        day: 'numeric',
                        hour: '2-digit',
                        minute: '2-digit',
                      })}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
}
