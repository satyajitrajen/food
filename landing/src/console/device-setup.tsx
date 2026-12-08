import React, { useState } from 'react';
import { ApiError, api } from './api';
import { ConsoleDialog, CopyField, useDialogs } from './dialog';

const LIMITS = {
  ownerPasswordMaxBytes: 72,
  ownerPINMinDigits: 4,
  ownerPINMaxDigits: 6,
} as const;
const validPIN = new RegExp(`^[0-9]{${LIMITS.ownerPINMinDigits},${LIMITS.ownerPINMaxDigits}}$`);
const problem = (err: unknown) => err instanceof ApiError ? err.message : 'Could not reach the server. Try again.';

export function DeviceSetup() {
  const { confirm } = useDialogs();
  const [code, setCode] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [reset, setReset] = useState(false);
  const [message, setMessage] = useState('');
  const [error, setError] = useState('');

  const reveal = async () => {
    setBusy(true);
    setError('');
    try {
      setCode((await api.pairing()).org_code);
    } catch (e) {
      setError(problem(e));
    } finally {
      setBusy(false);
    }
  };

  const rotate = async () => {
    setBusy(true);
    setError('');
    setMessage('');
    try {
      if (code !== '' && !await confirm({
        title: 'Replace the pairing code?',
        message: 'The old code will no longer work. Use the new code on any device that asks to be set up again.',
        confirmLabel: 'Replace code',
      })) return;
      setCode(String((await api.rotateCode()).org_code ?? ''));
    } catch (e) {
      setError(problem(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="console-form">
      <p className="console-text">
        In the POS app, open Set Up This Device, enter this organization’s code,
        then choose the outlet and your staff profile. Enter your own POS PIN to sign in.
        Only share the code with people setting up your terminals.
      </p>
      {error && <div role="alert" className="console-banner console-banner-error">{error}</div>}
      {message && <div role="status" className="console-banner console-banner-ok">{message}</div>}
      {code && <CopyField label="Current organization code" value={code} />}
      {code === '' && <p className="console-help">This organization does not have an active code yet.</p>}
      <div className="console-row">
        {code === null
          ? <button type="button" className="console-btn console-btn-ghost console-btn-sm" disabled={busy} onClick={reveal}>Show organization code</button>
          : <button type="button" className="console-btn console-btn-ghost console-btn-sm" disabled={busy} onClick={rotate}>
              {code ? 'Replace code' : 'Create code'}
            </button>}
        <button type="button" className="console-btn console-btn-ghost console-btn-sm" disabled={busy} onClick={() => {
          setMessage('');
          setReset(true);
        }}>Reset owner POS PIN</button>
      </div>
      <p className="console-help">The initial owner PIN cannot be shown again. This resets only the owner’s POS PIN, not staff PINs or your console password.</p>
      {reset && <ResetOwnerPIN
        onClose={() => setReset(false)}
        onSuccess={() => {
          setReset(false);
          setMessage('Owner POS PIN reset. Connect the terminal to the internet, choose the owner profile, and sign in with your new PIN.');
        }}
      />}
    </div>
  );
}

function ResetOwnerPIN({ onClose, onSuccess }: { onClose: () => void; onSuccess: () => void }) {
  const [password, setPassword] = useState('');
  const [pin, setPIN] = useState('');
  const [again, setAgain] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [fields, setFields] = useState<{ password?: string; pin?: string; again?: string }>({});

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (busy) return;
    setError('');
    const next: typeof fields = {};
    if (!password || new TextEncoder().encode(password).length > LIMITS.ownerPasswordMaxBytes) {
      next.password = 'Enter your current owner account password (up to 72 bytes).';
    }
    if (!validPIN.test(pin)) next.pin = 'Use 4–6 digits.';
    if (!again || again !== pin) next.again = 'Confirm the new PIN.';
    setFields(next);
    if (Object.keys(next).length) {
      document.getElementById(`owner-reset-${Object.keys(next)[0]}`)?.focus();
      return;
    }
    setBusy(true);
    try {
      await api.resetOwnerPIN(password, pin);
      onSuccess();
    } catch (e) {
      if (e instanceof ApiError && ['invalid_password_length', 'invalid_current_password'].includes(e.code)) {
        setFields({ password: e.message });
      } else if (e instanceof ApiError && ['pin_taken', 'invalid_pin'].includes(e.code)) {
        setFields({ pin: e.message });
      } else {
        setError(problem(e));
      }
    } finally {
      setBusy(false);
    }
  };

  return (
    <ConsoleDialog title="Reset owner POS PIN" compact onClose={() => { if (!busy) onClose(); }}>
      <form className="console-form" onSubmit={submit} noValidate>
        <p className="console-help">Enter your owner console password to replace the PIN. The old PIN stops working for online sign-in.</p>
        {error && <div role="alert" className="console-banner console-banner-error">{error}</div>}
        <div className="console-field">
          <label htmlFor="owner-reset-password">Current owner account password</label>
          <input id="owner-reset-password" className="console-input" type="password" autoComplete="current-password"
            data-autofocus maxLength={LIMITS.ownerPasswordMaxBytes} value={password} disabled={busy}
            aria-invalid={Boolean(fields.password)} aria-describedby={fields.password ? 'owner-reset-password-error' : undefined}
            onChange={(e) => { setPassword(e.target.value); setFields((f) => ({ ...f, password: undefined })); }} />
          {fields.password && <span id="owner-reset-password-error" className="console-help" role="alert">{fields.password}</span>}
        </div>
        <div className="console-field">
          <label htmlFor="owner-reset-pin">New POS PIN</label>
          <input id="owner-reset-pin" className="console-input" type="password" autoComplete="new-password" inputMode="numeric"
            maxLength={LIMITS.ownerPINMaxDigits} value={pin} disabled={busy}
            aria-invalid={Boolean(fields.pin)} aria-describedby="owner-reset-pin-help"
            onChange={(e) => { setPIN(e.target.value); setFields((f) => ({ ...f, pin: undefined, again: undefined })); }} />
          <span id="owner-reset-pin-help" className="console-help" role={fields.pin ? 'alert' : undefined}>{fields.pin ?? 'Use 4–6 digits.'}</span>
        </div>
        <div className="console-field">
          <label htmlFor="owner-reset-again">Confirm new POS PIN</label>
          <input id="owner-reset-again" className="console-input" type="password" autoComplete="new-password" inputMode="numeric"
            maxLength={LIMITS.ownerPINMaxDigits} value={again} disabled={busy}
            aria-invalid={Boolean(fields.again)} aria-describedby={fields.again ? 'owner-reset-again-error' : undefined}
            onChange={(e) => { setAgain(e.target.value); setFields((f) => ({ ...f, again: undefined })); }} />
          {fields.again && <span id="owner-reset-again-error" className="console-help" role="alert">{fields.again}</span>}
        </div>
        <div className="console-row console-dialog-actions">
          <button type="button" className="console-btn console-btn-ghost" disabled={busy} onClick={onClose}>Cancel</button>
          <button className="console-btn console-btn-primary" disabled={busy}>{busy ? 'Resetting…' : 'Reset PIN'}</button>
        </div>
      </form>
    </ConsoleDialog>
  );
}
