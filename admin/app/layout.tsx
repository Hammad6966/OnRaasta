'use client';

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { browserClient, clearAdminSession } from '../lib/admin-api';
import { usePathname } from 'next/navigation';
import {
  LayoutDashboard,
  Users,
  Shield,
  BarChart2,
  ClipboardList,
  Siren,
  Scale,
  PanelLeft,
  LogOut,
  Route,
} from 'lucide-react';
import './globals.css';

const NAV = [
  { label: 'Dashboard',    href: '/',            icon: LayoutDashboard },
  { label: 'Users',        href: '/users',       icon: Users           },
  { label: 'Verification', href: '/verification',icon: Shield          },
  { label: 'Analytics',    href: '/analytics',   icon: BarChart2       },
  { label: 'Jobs',         href: '/jobs',        icon: ClipboardList   },
  { label: 'Disputes',     href: '/disputes',    icon: Scale           },
  { label: 'SOS Alerts',   href: '/sos',         icon: Siren           },
];

const NO_SIDEBAR = ['/login'];

function Sidebar() {
  const pathname = usePathname();
  const [expanded, setExpanded] = useState(false);

  return (
    <aside
      className="flex flex-col border-b border-brand-border bg-brand-surface lg:fixed lg:inset-y-0 lg:left-0 lg:z-50 lg:w-60 lg:border-b-0 lg:border-r"
    >
      {/* Logo */}
      <div className="flex items-center justify-between gap-3 border-brand-border px-4 py-4 lg:border-b lg:px-5 lg:py-6">
        <div className="flex min-w-0 items-center gap-3">
          <span className="grid size-10 shrink-0 place-items-center rounded-lg bg-brand-primary/15 text-blue-300"><Route size={20} aria-hidden="true" /></span>
          <div>
            <span className="font-syne text-xl font-bold tracking-tight">On<span className="text-brand-accent">Raasta</span></span>
            <p className="text-xs text-brand-textSecondary">Administration</p>
          </div>
        </div>
        <button type="button" className="admin-action lg:hidden" aria-controls="admin-navigation"
          aria-expanded={expanded} onClick={() => setExpanded(value => !value)}>
          <PanelLeft size={18} aria-hidden="true" /> Menu
        </button>
      </div>

      {/* Nav */}
      <nav id="admin-navigation" aria-label="Admin pages" className={`${expanded ? 'grid' : 'hidden'} grid-cols-2 gap-1 px-4 pb-4 sm:grid-cols-3 lg:block lg:flex-1 lg:space-y-1 lg:overflow-y-auto lg:py-5`}>
        {NAV.map(({ label, href, icon: Icon }) => {
          const active =
            href === '/' ? pathname === '/' : pathname.startsWith(href);
          return (
            <Link
              key={href}
              href={href}
              onClick={() => setExpanded(false)}
              aria-current={active ? 'page' : undefined}
              className={`flex min-h-11 items-center gap-2 rounded-lg border px-3 py-2 text-sm font-semibold transition-colors ${
                active
                  ? 'border-brand-primary/30 bg-brand-primary/15 text-blue-200'
                  : 'border-transparent text-brand-textSecondary hover:bg-brand-surfaceVariant hover:text-white'
              }`}
            >
              <Icon size={18} className="shrink-0" aria-hidden="true" />
              {label}
            </Link>
          );
        })}
      </nav>

      {/* Footer */}
      <div className={`${expanded ? 'block' : 'hidden'} border-t border-brand-border px-4 py-4 lg:block`}>
        <button className="admin-action w-full justify-start" onClick={() => { clearAdminSession(); window.location.replace('/login'); }}>
          <LogOut size={17} aria-hidden="true" /> Sign out
        </button>
      </div>
    </aside>
  );
}

function Shell({ children }: { children: React.ReactNode }) {
  const pathname = usePathname();
  const hideSidebar = NO_SIDEBAR.includes(pathname);
  const [ready, setReady] = useState(false);
  useEffect(() => {
    if (hideSidebar) { setReady(false); return; }
    const client = browserClient();
    let timer: ReturnType<typeof setTimeout>;
    const check = () => {
      clearTimeout(timer);
      const token = client.token();
      if (!token) { clearAdminSession(); window.location.replace('/login'); return; }
      setReady(true);
      const expiry = JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).exp * 1000;
      timer = setTimeout(check, Math.max(1, expiry - Date.now()));
    };
    check(); window.addEventListener('focus', check);
    return () => { clearTimeout(timer); window.removeEventListener('focus', check); };
  }, [pathname, hideSidebar]);

  if (hideSidebar) {
    return <>{children}</>;
  }

  if (!ready) return <p role="status" className="p-8 text-brand-textSecondary">Checking administrative session…</p>;
  return (
    <>
      <a href="#admin-content" className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-[60] focus:rounded-lg focus:bg-brand-surface focus:p-3">Skip to content</a>
      <Sidebar />
      <main id="admin-content" className="min-w-0 bg-brand-bg px-4 py-5 sm:px-7 sm:py-7 lg:ml-60">
        <div className="mx-auto max-w-[96rem]">{children}</div>
      </main>
    </>
  );
}

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>
        <Shell>{children}</Shell>
      </body>
    </html>
  );
}
