'use client';

import { useEffect, useState } from 'react';
import { io } from 'socket.io-client';
import { ADMIN_API, browserClient } from './admin-api';

export function useAdminSos(onRefresh: () => void) {
  const [live, setLive] = useState(false);
  useEffect(() => {
    setLive(false);
    const token = browserClient().token();
    if (!token) return;
    const socket = io(`${new URL(ADMIN_API, window.location.href).origin}/admin`, {
      auth: { token }, transports: ['websocket'],
    });
    let debounce: ReturnType<typeof setTimeout> | undefined;
    const invalidate = () => {
      clearTimeout(debounce);
      debounce = setTimeout(onRefresh, 300);
    };
    socket.on('connect', () => { setLive(true); invalidate(); });
    socket.on('disconnect', () => setLive(false));
    socket.on('connect_error', () => setLive(false));
    socket.on('sos:changed', invalidate);
    const fallback = setInterval(() => {
      if (!document.hidden && !socket.connected) onRefresh();
    }, 30000);
    return () => {
      clearTimeout(debounce);
      clearInterval(fallback);
      socket.removeAllListeners();
      socket.disconnect();
    };
  }, [onRefresh]);
  return live;
}
