import { useState } from 'react';
import { api, type MenuImportResult } from './api';

type Outlet = { id: string; name: string };
const sample = 'name,category,price_inr,diet\nMasala Chai,Drinks,49.50,veg\n';
const inr = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' });

export function MenuImport({ outlets }: { outlets: Outlet[] }) {
  const [outletId, setOutletId] = useState('');
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [pendingPreview, setPreview] = useState<{ outletId: string; csv: string; result: MenuImportResult } | null>(null);
  const target = outlets.find(o => o.id === outletId) ?? outlets[0];
  const preview = pendingPreview?.outletId === target?.id ? pendingPreview : null;

  function clearPreview() {
    setPreview(null);
    setNotice('');
    setError('');
  }

  async function submit(apply: boolean) {
    if (!target || !file || busy || (apply && !preview?.result.preview_token)) return;
    setError('');
    setNotice('');
    if (!apply) setPreview(null);
    setBusy(true);
    try {
      if (file.size > 128 * 1024) throw new Error('Choose a CSV file no larger than 128 KB.');
      const csv = apply && preview
        ? preview.csv
        : new TextDecoder('utf-8', { fatal: true }).decode(await file.arrayBuffer());
      const result = await api.importMenu(target.id, csv, apply ? preview?.result.preview_token : undefined);
      if (apply) {
        setPreview(null);
        setNotice(`${result.new} added to ${target.name}; ${result.skipped} skipped.`);
      } else if (result.preview_token) {
        setPreview({ outletId: target.id, csv, result });
      } else {
        throw new Error('The server did not confirm the preview. Try again.');
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not import the menu.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="console-card" aria-labelledby="menu-import-title" id="menu-import">
      <h2 className="console-section-title" id="menu-import-title">Import dishes</h2>
      <p className="console-help">Preview up to 500 dishes. Matching names in the same category, including deleted dishes, are skipped. Existing dishes are not changed.</p>
      <p><a download="menu-template.csv" href={`data:text/csv;charset=utf-8,${encodeURIComponent(sample)}`}>Download CSV template</a></p>
      <form className="console-form" onSubmit={e => { e.preventDefault(); void submit(false); }}>
        <div className="console-field">
          <label htmlFor="menu-import-outlet">Outlet</label>
          <select className="console-input" id="menu-import-outlet" value={target?.id ?? ''} disabled={busy || !target}
            onChange={e => { setOutletId(e.target.value); clearPreview(); }}>
            {outlets.map(o => <option key={o.id} value={o.id}>{o.name}</option>)}
          </select>
        </div>
        <div className="console-field">
          <label htmlFor="menu-import-file">CSV file (UTF-8, up to 128 KB)</label>
          <input className="console-input" id="menu-import-file" type="file" accept=".csv,text/csv" required disabled={busy}
            onChange={e => { setFile(e.target.files?.[0] ?? null); clearPreview(); }} />
        </div>
        <div className="console-row">
          <button type="submit" className="console-btn console-btn-ghost" disabled={busy || !target || !file}>Preview</button>
          {preview && <button type="button" className="console-btn console-btn-primary" disabled={busy || preview.result.new === 0}
            onClick={() => void submit(true)}>Import {preview.result.new} {preview.result.new === 1 ? 'dish' : 'dishes'}</button>}
        </div>
      </form>
      {busy && <p role="status">Reading menu…</p>}
      {error && <p className="console-banner console-banner-error" role="alert">{error}</p>}
      {notice && <p className="console-banner console-banner-ok" role="status">{notice}</p>}
      {preview && (
        <details open>
          <summary>{preview.result.new} to add, {preview.result.skipped} to skip</summary>
          <ul className="console-list" style={{ maxHeight: 280, overflow: 'auto' }}>
            {preview.result.rows.map((row, i) => <li className="console-item" key={i}>
              <span>{row.name} · {row.category} · {inr.format(row.price_paise / 100)} · {row.vegetarian ? 'Veg' : 'Non-veg'}</span>
              <span>{row.action === 'add' ? 'Add' : 'Skip'}</span>
            </li>)}
          </ul>
        </details>
      )}
    </section>
  );
}
