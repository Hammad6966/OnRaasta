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
    <div className="bg-[#0F2040] rounded-2xl p-6 border border-[#1E3A5F] relative overflow-hidden">
      <div
        className="absolute top-4 right-4 p-2 rounded-xl"
        style={{ backgroundColor: `${iconColor}20` }}
      >
        <span style={{ color: iconColor }}>{icon}</span>
      </div>
      <p className="text-[#94A3B8] text-sm mb-2">{label}</p>
      <p className="text-3xl font-bold text-white" style={{ fontFamily: 'Syne, sans-serif' }}>
        {value}
      </p>
      {trend && (
        <p className="text-[#22C55E] text-xs mt-2 flex items-center gap-1">
          <TrendingUp size={12} /> {trend}
        </p>
      )}
      {detail && <p className="text-slate-400 text-xs mt-2">{detail}</p>}
    </div>
  );
}

// ── Status badge ──────────────────────────────────────────────────────────────

const STATUS_STYLES: Record<string, string> = {
  pending:     'bg-yellow-500/10 text-yellow-400 border-yellow-500/30',
  bidding:     'bg-blue-500/10   text-blue-400   border-blue-500/30',
  accepted:    'bg-green-500/10  text-green-400  border-green-500/30',
  en_route:    'bg-blue-500/10   text-blue-400   border-blue-500/30',
  arrived:     'bg-orange-500/10 text-orange-400 border-orange-500/30',
  in_progress: 'bg-orange-500/10 text-orange-400 border-orange-500/30',
  disputed:    'bg-orange-500/10 text-orange-400 border-orange-500/30',
  completed:   'bg-green-500/10  text-green-400  border-green-500/30',
  cancelled:   'bg-red-500/10    text-red-400    border-red-500/30',
};

function StatusBadge({ status }: { status: string }) {
  const cls = STATUS_STYLES[status] ?? 'bg-gray-500/10 text-gray-400 border-gray-500/30';
  return (
    <span className={`inline-flex items-center px-2 py-0.5 rounded-md text-xs font-medium border capitalize ${cls}`}>
      {status.replace(/_/g, ' ')}
    </span>
  );
}

// ── Donut colours ─────────────────────────────────────────────────────────────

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
      <div role="status" aria-label="Loading dashboard" className="flex items-center justify-center h-64">
        <div className="w-8 h-8 border-2 border-[#2563EB] border-t-transparent rounded-full animate-spin" />
      </div>
    );
  }

  return (
    <div>
      {/* Header */}
      <div className="mb-8">
        <h1 className="text-2xl font-bold text-white" style={{ fontFamily: 'Syne, sans-serif' }}>
          Dashboard
        </h1>
        <p className="text-[#94A3B8] text-sm mt-1">
          Data refreshes every 60 seconds
        </p>
      </div>

      {error && <p role="alert" className="text-red-400 mb-4">{error} <button className="underline" onClick={fetchAll}>Retry</button></p>}
      <div role="status" className={`mb-4 rounded-lg border px-4 py-3 ${sos && sos > 0 ? 'border-red-500 bg-red-950' : 'border-[#1E3A5F]'}`}>
        <Link href="/sos" className="font-semibold underline">
          {sos == null ? 'SOS status unavailable' : sos === 0 ? 'No active SOS reports' : `${sos} active SOS report${sos === 1 ? '' : 's'}`}
        </Link>
        <span className="ml-3 text-sm text-slate-300">{liveSos ? 'Live updates' : 'Polling fallback'}</span>
        <button onClick={refreshSos} className="ml-3 text-sm underline">Refresh SOS</button>
      </div>
      <p className="text-[#94A3B8] mb-4">{stats ? `Completed jobs: ${stats.bookedTotals.completedJobs}; incomplete financial records excluded: ${stats.bookedTotals.unpricedJobs}` : 'Dashboard data unavailable'}</p>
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
        <div className="bg-[#0F2040] rounded-2xl p-6 border border-[#1E3A5F]">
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
            <div className="flex items-center justify-center h-[220px] text-[#94A3B8] text-sm">
              {jobsChart === null ? 'Job chart unavailable' : 'No job activity recorded'}
            </div>
          )}
        </div>

        {/* Donut chart */}
        <div className="bg-[#0F2040] rounded-2xl p-6 border border-[#1E3A5F]">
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
            <div className="flex items-center justify-center h-[240px] text-[#94A3B8] text-sm">
              {faults === null ? 'Fault chart unavailable' : 'No classified faults recorded'}
            </div>
          )}
        </div>
      </div>

      {/* Recent jobs table */}
      <div className="bg-[#0F2040] rounded-2xl p-6 border border-[#1E3A5F]">
        <h2
          className="text-white font-semibold mb-5"
          style={{ fontFamily: 'Syne, sans-serif' }}
        >
          Recent Jobs
        </h2>

        {!recentJobs?.length ? (
          <p className="text-[#94A3B8] text-sm text-center py-8">{recentJobs === null ? 'Recent jobs unavailable' : 'No jobs yet'}</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr>
                  {['Job ID', 'User', 'Status', 'Fault', 'Booked Amount', 'Time'].map((h) => (
                    <th
                      key={h}
                      className="text-left text-xs text-[#94A3B8] uppercase tracking-wider pb-3 pr-6 font-medium whitespace-nowrap"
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
                    className="border-t border-[#1E3A5F] hover:bg-[#0D1B2E] transition-colors"
                  >
                    <td className="py-3 pr-6 text-[#94A3B8] font-mono text-xs">
                      <Link href={`/jobs/${job._id}`} className="text-blue-200 underline">#{job.jobId}</Link>
                    </td>
                    <td className="py-3 pr-6 text-white">{job.user}</td>
                    <td className="py-3 pr-6">
                      <StatusBadge status={job.status} />
                    </td>
                    <td className="py-3 pr-6 text-[#94A3B8] capitalize">{job.fault}</td>
                    <td className="py-3 pr-6 text-white">
                      {job.amount != null ? `PKR ${job.amount.toLocaleString()}` : '—'}
                    </td>
                    <td className="py-3 text-[#94A3B8] whitespace-nowrap flex items-center gap-1 pt-4">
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
