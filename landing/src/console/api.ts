// Hishobkr Console API layer — talks to the Go SaaS backend.
function apiBaseUrl(): string {
  const env = (import.meta as any).env;
  if (env && env.VITE_FOODPOS_API_URL) return env.VITE_FOODPOS_API_URL;
  // The same server answers on hishobkr.*; calling food.* from there is blocked by CORS.
  if (typeof window !== 'undefined' && window.location.hostname === 'hishobkr.nexorytechnologies.com') return '';
  return 'https://food.nexorytechnologies.com';
}
export const API_BASE: string = apiBaseUrl();

export type ConsoleRole = 'owner' | 'admin';

export interface ConsoleSession {
  token: string;
  refresh: string;
  role: ConsoleRole;
  name: string;
  email: string;
  accountRole?: 'owner' | 'admin';
  orgId?: string;
  orgName?: string;
}

export class ApiError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

async function request(
  path: string,
  opts: { method?: string; body?: unknown; token?: string; retry?: boolean } = {},
): Promise<any> {
  const headers: Record<string, string> = { 'Content-Type': 'application/json' };
  if (opts.token) headers.Authorization = `Bearer ${opts.token}`;
  const res = await fetch(`${API_BASE}${path}`, {
    method: opts.method ?? 'GET',
    headers,
    body: opts.body === undefined ? undefined : JSON.stringify(opts.body),
  });
  let data: any = null;
  try {
    data = await res.json();
  } catch {
    /* empty body */
  }
  if (res.status === 401 && opts.token && !opts.retry) {
    const refreshed = await refreshTokens(opts.token);
    if (refreshed) return request(path, { ...opts, token: refreshed, retry: true });
  }
  if (!res.ok) {
    const err = data?.error ?? {};
    throw new ApiError(res.status, err.code ?? 'error', err.message ?? `Request failed (${res.status})`);
  }
  return data;
}

// ---- session helpers ----
const SESSION_KEY = 'foodpos.console.session.v1';

export function loadSession(): ConsoleSession | null {
  try {
    const raw = localStorage.getItem(SESSION_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as ConsoleSession;
    return parsed.token ? parsed : null;
  } catch {
    return null;
  }
}

export function saveSession(s: ConsoleSession) {
  localStorage.setItem(SESSION_KEY, JSON.stringify(s));
}

export function clearSession() {
  localStorage.removeItem(SESSION_KEY);
}

async function refreshTokens(previousToken: string): Promise<string | null> {
  const session = loadSession();
  if (!session || session.token !== previousToken) return null;
  try {
    const data = await request(
      session.role === 'admin' ? '/api/v1/admin/refresh' : '/api/v1/auth/account/refresh',
      { method: 'POST', body: { refresh_token: session.refresh } },
    );
    if (data && data.token && data.refresh_token) {
      if (loadSession()?.token !== previousToken) return null;
      saveSession({
        ...session,
        token: data.token,
        refresh: data.refresh_token,
      });
      return String(data.token);
    }
  } catch {
    /* fall through */
  }
  if (loadSession()?.token === previousToken) clearSession();
  return null;
}

// ---- auth ----
export async function loginOwner(email: string, password: string): Promise<ConsoleSession> {
  const data = await request('/api/v1/auth/account/login', {
    method: 'POST',
    body: { email, password },
  });
  const org = data.org ?? {};
  const session: ConsoleSession = {
    token: data.token,
    refresh: data.refresh_token,
    role: 'owner',
    accountRole: data.account?.role,
    name: data.account?.name ?? email,
    email,
    orgId: String(org.id ?? ''),
    orgName: String(org.name ?? ''),
  };
  saveSession(session);
  return session;
}

export async function loginAdmin(email: string, password: string): Promise<ConsoleSession> {
  const data = await request('/api/v1/admin/login', {
    method: 'POST',
    body: { email, password },
  });
  const session: ConsoleSession = {
    token: data.token,
    refresh: data.refresh_token,
    role: 'admin',
    name: data.admin?.name ?? email,
    email,
  };
  saveSession(session);
  return session;
}

export interface RegisterPayload {
  org_name: string;
  owner_name: string;
  email: string;
  password: string;
  phone?: string;
  gstin?: string;
  outlet_name: string;
  terminal?: string;
  plan_code?: string;
}

// Sales WhatsApp line (digits incl. country code): the Nexory Technologies
// number, overridable per deployment with VITE_FOODPOS_WHATSAPP.
export const WHATSAPP_NUMBER: string =
  ((import.meta as any).env && (import.meta as any).env.VITE_FOODPOS_WHATSAPP) || '918055495055';

export const SUPPORT_EMAIL = 'hishobkr@nexorytechnologies.com';

export interface LeadPayload {
  restaurant_name: string;
  contact_name?: string;
  phone: string;
  city?: string;
  outlet_format?: string;
  plan_interest?: string;
  source?: string;
}

export async function createLead(payload: LeadPayload): Promise<{ id: string }> {
  return request('/api/v1/leads', { method: 'POST', body: payload });
}

export interface RegisterResult {
  orgCode: string;
  ownerPIN: string;
  signedIn: boolean;
}

export async function registerOrg(payload: RegisterPayload): Promise<RegisterResult> {
  const data = await request('/api/v1/auth/register', { method: 'POST', body: payload });
  let signedIn = false;
  if (data.token && data.refresh_token) {
    try {
      saveSession({
        token: data.token,
        refresh: data.refresh_token,
        role: 'owner',
        accountRole: 'owner',
        name: payload.owner_name.trim(),
        email: payload.email.trim().toLowerCase(),
        orgId: data.org?.id,
        orgName: data.org?.name,
      });
      signedIn = true;
    } catch {
      // Registration is complete even if the browser blocks storage.
    }
  }
  return { orgCode: data.org_code, ownerPIN: data.admin_pin, signedIn };
}

// ---- password reset / e-mail verification (links come from backend mail) ----

// Always resolves with a neutral message when the request is accepted; the
// backend never reveals whether the account exists.
export async function forgotPassword(email: string): Promise<{ delivered: boolean; message: string }> {
  return request('/api/v1/auth/account/forgot', { method: 'POST', body: { email } });
}

export async function resetPassword(token: string, newPassword: string): Promise<{ reset: boolean }> {
  return request('/api/v1/auth/account/reset', {
    method: 'POST',
    body: { token, new_password: newPassword },
  });
}

export async function verifyEmail(token: string): Promise<{ verified: boolean }> {
  return request('/api/v1/auth/account/verify', { method: 'POST', body: { token } });
}

// ---- Razorpay auto-renew ----

export interface RazorpaySubscriptionStart {
  subscription_id: string;
  key_id: string;
  plan_code: string;
  plan_name: string;
  amount_paise: number;
  currency: string;
  registration_paise: number;
}

// Creates a hosted Razorpay subscription for the org's current plan; open
// checkout.js with the returned subscription_id + key_id.
export async function startAutoRenew(): Promise<RazorpaySubscriptionStart> {
  return request('/api/v1/saas/subscription/razorpay', { method: 'POST', token: sessionToken() });
}

// ---- owner APIs ----
export interface MenuImportResult {
  preview_token?: string;
  new: number;
  skipped: number;
  rows: {
    name: string;
    category: string;
    price_paise: number;
    vegetarian: boolean;
    action: 'add' | 'skip';
  }[];
}

export const api = {
  me: () => request('/api/v1/saas/me', { token: sessionToken() }),
  // Lists default to [] so an empty org never renders null.length.
  org: async () => {
    const d: any = await request('/api/v1/saas/org', { token: sessionToken() });
    return { ...d, outlets: d?.outlets ?? [], staff: d?.staff ?? [], invoices: d?.invoices ?? [], events: d?.events ?? [] };
  },
  createOutlet: (body: Record<string, unknown>) =>
    request('/api/v1/saas/outlets', { method: 'POST', body, token: sessionToken() }),
  importMenu: (outletId: string, csv: string, previewToken?: string): Promise<MenuImportResult> =>
    request('/api/v1/saas/menu/import', {
      method: 'POST', body: { outlet_id: outletId, csv, apply: Boolean(previewToken), preview_token: previewToken }, token: sessionToken(),
    }),
  createStaff: (body: Record<string, unknown>) =>
    request('/api/v1/saas/staff', { method: 'POST', body, token: sessionToken() }),
  pairing: (): Promise<{ org_code: string }> =>
    request('/api/v1/saas/org/pairing', { token: sessionToken() }),
  rotateCode: () =>
    request('/api/v1/saas/org/rotate-code', { method: 'POST', token: sessionToken() }),
  resetOwnerPIN: (password: string, newPIN: string): Promise<{ reset: boolean }> =>
    request('/api/v1/saas/org/owner-pin/reset', {
      method: 'POST', body: { password, new_pin: newPIN }, token: sessionToken(),
    }),
  cancelSubscription: () =>
    request('/api/v1/saas/subscription/cancel', { method: 'POST', token: sessionToken() }),

  adminOrgs: (status?: string) =>
    request(`/api/v1/admin/orgs${status ? `?status=${encodeURIComponent(status)}` : ''}`, {
      token: sessionToken(),
    }),
  adminOrgDetail: (id: string) => request(`/api/v1/admin/orgs/${id}`, { token: sessionToken() }),
  adminActivate: (id: string, body: Record<string, unknown>) =>
    request(`/api/v1/admin/orgs/${id}/activate`, { method: 'POST', body, token: sessionToken() }),
  adminExtend: (id: string, days: number, notes?: string) =>
    request(`/api/v1/admin/orgs/${id}/extend`, {
      method: 'POST',
      body: { days, notes },
      token: sessionToken(),
    }),
  adminSuspend: (id: string, notes?: string) =>
    request(`/api/v1/admin/orgs/${id}/suspend`, { method: 'POST', body: { notes }, token: sessionToken() }),
  adminCancel: (id: string, notes?: string) =>
    request(`/api/v1/admin/orgs/${id}/cancel`, { method: 'POST', body: { notes }, token: sessionToken() }),
  adminNotify: (id: string, title: string, body: string) =>
    request(`/api/v1/admin/orgs/${id}/notify`, { method: 'POST', body: { title, body }, token: sessionToken() }),
  adminStats: () => request('/api/v1/admin/stats', { token: sessionToken() }),
};

function sessionToken(): string {
  return loadSession()?.token ?? '';
}

// ---- invoice PDF (download via blob, auth header) ----
export async function downloadInvoicePdf(invoiceId: string, role: ConsoleRole): Promise<void> {
  const token = sessionToken();
  const base = role === 'admin' ? '/api/v1/admin' : '/api/v1/saas';
  const res = await fetch(`${API_BASE}${base}/invoices/${invoiceId}/pdf`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  if (!res.ok) throw new Error('Could not download the invoice');
  const blob = await res.blob();
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `invoice-${invoiceId}.pdf`;
  a.click();
  URL.revokeObjectURL(url);
}
