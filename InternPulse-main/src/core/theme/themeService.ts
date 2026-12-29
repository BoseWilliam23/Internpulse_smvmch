export type AppThemeMode = 'light' | 'dark';

const THEME_STORAGE_KEY = 'internpulse_theme_mode';
const listeners = new Set<(mode: AppThemeMode) => void>();

export function getThemeMode(): AppThemeMode {
  try {
    const saved = localStorage.getItem(THEME_STORAGE_KEY);
    if (saved === 'dark' || saved === 'light') {
      return saved;
    }
  } catch {
    // ignore storage errors
  }
  return 'light';
}

export function applyThemeMode(mode: AppThemeMode): void {
  if (typeof document !== 'undefined') {
    document.documentElement.classList.toggle('dark', mode === 'dark');
    document.documentElement.style.colorScheme = mode;
  }
}

export function setThemeMode(mode: AppThemeMode): void {
  try {
    localStorage.setItem(THEME_STORAGE_KEY, mode);
  } catch {
    // ignore storage errors
  }
  applyThemeMode(mode);
  listeners.forEach((cb) => cb(mode));
}

export function toggleThemeMode(): AppThemeMode {
  const next: AppThemeMode = getThemeMode() === 'dark' ? 'light' : 'dark';
  setThemeMode(next);
  return next;
}

export function initThemeMode(): AppThemeMode {
  const current = getThemeMode();
  applyThemeMode(current);
  return current;
}

export function subscribeThemeMode(cb: (mode: AppThemeMode) => void): () => void {
  listeners.add(cb);
  return () => listeners.delete(cb);
}
