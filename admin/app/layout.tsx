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

  return (
    <aside
      className="flex flex-col bg-[#0F2040] border-b lg:border-b-0 lg:border-r border-[#1E3A5F] lg:fixed lg:inset-y-0 lg:left-0 lg:w-60 lg:z-50"
    >
      {/* Logo */}
      <div className="px-6 py-6 border-b border-[#1E3A5F]">
        <span className="text-2xl font-bold" style={{ fontFamily: 'Syne, sans-serif' }}>
          <span className="text-white">On</span>
          <span className="text-[#F97316]">Raasta</span>
        </span>
        <p className="text-[#94A3B8] text-xs mt-1">Admin Dashboard</p>
      </div>

      {/* Nav */}
      <nav aria-label="Admin pages" className="flex flex-wrap gap-1 px-4 py-3 lg:block lg:flex-1 lg:py-6 lg:space-y-1 lg:overflow-y-auto">
        {NAV.map(({ label, href, icon: Icon }) => {
          const active =
            href === '/' ? pathname === '/' : pathname.startsWith(href);
          return (
            <Link
              key={href}
              href={href}
              aria-current={active ? 'page' : undefined}
              className={`flex items-center gap-3 px-4 py-3 rounded-lg text-sm font-medium transition-colors ${
                active
                  ? 'bg-[#2563EB] text-white'
                  : 'text-[#94A3B8] hover:text-white hover:bg-[#0D1B2E]'
              }`}
            >
              <Icon size={18} />
              {label}
            </Link>
          );
        })}
      </nav>

      {/* Footer */}
      <div className="px-6 py-4 border-t border-[#1E3A5F]">
        <button className="text-sm mb-3" onClick={() => { clearAdminSession(); window.location.replace('/login'); }}>Sign out</button>
        <p className="text-[#94A3B8] text-xs">© 2025 OnRaasta</p>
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

  if (!ready) return <p className="p-8">Checking administrative session...</p>;
  return (
    <>
      <Sidebar />
      <main className="min-h-screen bg-[#050A14] p-4 sm:p-8 lg:ml-60">
        {children}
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
