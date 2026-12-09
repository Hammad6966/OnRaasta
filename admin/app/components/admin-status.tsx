const positive = 'border-emerald-400/25 bg-emerald-500/10 text-emerald-200';
const attention = 'border-amber-400/25 bg-amber-500/10 text-amber-200';
const active = 'border-blue-400/25 bg-blue-500/10 text-blue-200';
const negative = 'border-red-400/25 bg-red-500/10 text-red-200';
const neutral = 'border-brand-border bg-brand-surfaceVariant text-brand-textSecondary';

const styles: Record<string, string> = {
  pending: attention, disputed: attention, open: attention, pending_review: attention,
  bidding: active, en_route: active, in_progress: active, active,
  accepted: positive, arrived: positive, completed: positive, resolved: positive, verified: positive, approved: positive,
  cancelled: negative, rejected: negative, suspended: negative,
  expired: neutral, declined: neutral,
};

export function AdminStatus({ status }: { status: string }) {
  return <span className={`inline-flex max-w-full items-center rounded-md border px-2 py-1 text-xs font-semibold capitalize ${styles[status] ?? neutral}`}>
    {status.replaceAll('_', ' ')}
  </span>;
}
