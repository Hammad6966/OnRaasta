'use client';

import { useState, useRef, useEffect, FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { Eye, EyeOff, Loader2, ShieldCheck } from 'lucide-react';
import { BrandLogo } from '../components/brand-logo';

import { ADMIN_API as API, saveAdminSession } from '../../lib/admin-api';

export default function LoginPage() {
  const router = useRouter();
  const pending = useRef(false);
  const mounted = useRef(false);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);

  const [email,    setEmail]    = useState('');
  const [password, setPassword] = useState('');
  const [showPw,   setShowPw]   = useState(false);
  const [loading,  setLoading]  = useState(false);
  const [error,    setError]    = useState('');

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (pending.current) return;
    pending.current = true;
    const expectedSession = sessionStorage.getItem('admin_token');
    setError('');
    setLoading(true);

    try {
      const res  = await fetch(`${API}/login`, {
        method:  'POST',
        headers: { 'Content-Type': 'application/json' },
        body:    JSON.stringify({ email, password }),
      });
      const data = await res.json();
      if (!mounted.current || sessionStorage.getItem('admin_token') !== expectedSession) return;

      if (!res.ok || !data.success) {
        setError(data.message || 'Invalid credentials');
        return;
      }

      saveAdminSession(data.token);
      router.push('/');
    } catch {
      if (mounted.current) setError('Server unreachable. Check that the backend is running.');
    } finally {
      pending.current = false;
      if (mounted.current) setLoading(false);
    }
  }

  return (
    <main className="grid min-h-screen place-items-center bg-brand-bg p-4 sm:p-8">
      <div className="admin-panel grid w-full max-w-[54rem] overflow-hidden lg:grid-cols-[.9fr_1.1fr]">
        <div className="hidden flex-col justify-between border-r border-brand-border bg-[#10274B] p-9 lg:flex">
          <BrandLogo size={56} />
          <div>
            <p className="font-syne text-3xl font-bold tracking-tight">On<span className="text-brand-accent">Raasta</span></p>
            <p className="mt-3 max-w-xs text-sm leading-relaxed text-blue-100">Manage roadside requests, mechanic verification and emergency alerts.</p>
          </div>
        </div>
        <div className="p-6 sm:p-9">
        {/* Logo */}
        <div className="mb-7">
          <div className="mb-3 flex items-center gap-3 lg:hidden">
            <BrandLogo />
            <p className="font-syne text-xl font-bold">On<span className="text-brand-accent">Raasta</span></p>
          </div>
          <h1 className="font-syne text-3xl font-bold tracking-tight">Admin sign in</h1>
        </div>

        {/* Error */}
        {error && (
          <div role="alert" className="admin-error mb-5">
            {error}
          </div>
        )}

        {/* Form */}
        <form onSubmit={handleSubmit} className="space-y-4" aria-busy={loading}>
          {/* Email */}
          <div>
            <label htmlFor="admin-email" className="block text-xs text-brand-textSecondary uppercase tracking-wider mb-2 font-medium">
              Email
            </label>
            <input
              type="email"
              id="admin-email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              placeholder="admin@onraasta.com"
              required
              autoComplete="email"
              className="w-full bg-brand-surfaceVariant border border-brand-border rounded-xl p-3 text-white placeholder-brand-textSecondary text-sm outline-none focus:border-brand-primary transition-colors"
            />
          </div>

          {/* Password */}
          <div>
            <label htmlFor="admin-password" className="block text-xs text-brand-textSecondary uppercase tracking-wider mb-2 font-medium">
              Password
            </label>
            <div className="relative">
              <input
                type={showPw ? 'text' : 'password'}
                id="admin-password"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder="••••••••"
                required
                autoComplete="current-password"
                className="w-full bg-brand-surfaceVariant border border-brand-border rounded-xl p-3 pr-11 text-white placeholder-brand-textSecondary text-sm outline-none focus:border-brand-primary transition-colors"
              />
              <button
                type="button"
                onClick={() => setShowPw((v) => !v)}
                className="absolute right-1 top-1/2 grid size-10 -translate-y-1/2 place-items-center rounded-lg text-brand-textSecondary transition-colors hover:text-white"
                aria-label={showPw ? 'Hide password' : 'Show password'}
              >
                {showPw ? <EyeOff size={16} /> : <Eye size={16} />}
              </button>
            </div>
          </div>

          {/* Submit */}
          <button
            type="submit"
            disabled={loading}
            className="mt-2 flex min-h-11 w-full items-center justify-center gap-2 rounded-lg bg-brand-primary px-4 py-3 text-sm font-semibold text-white transition-colors hover:bg-blue-700 disabled:opacity-60"
          >
            {loading ? (
              <>
                <Loader2 size={16} className="animate-spin" />
                Signing in…
              </>
            ) : (
              'Sign In'
            )}
          </button>
        </form>

        <p className="mt-6 flex items-center gap-2 text-xs text-brand-textSecondary">
          <ShieldCheck size={15} aria-hidden="true" /> Authorized administrator access only.
        </p>
        </div>
      </div>
    </main>
  );
}
