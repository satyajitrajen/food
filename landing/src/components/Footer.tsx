import React from 'react';
import { useRouter } from '../router';
import { WHATSAPP_NUMBER, SUPPORT_EMAIL } from '../console/api';
import { MessageCircle, Mail, MapPin } from 'lucide-react';

export const Footer: React.FC = () => {
  const { navigate } = useRouter();

  const handleLink = (e: React.MouseEvent<HTMLAnchorElement>, path: string) => {
    e.preventDefault();
    navigate(path);
  };

  const handleSection = (e: React.MouseEvent<HTMLAnchorElement>, sectionId: string) => {
    e.preventDefault();
    navigate('/');
    setTimeout(() => {
      const el = document.getElementById(sectionId);
      if (el) el.scrollIntoView({ behavior: 'smooth' });
    }, 50);
  };

  return (
    <footer className="footer">
      <div className="t-container">
        <div className="footer-grid">
          {/* Brand Col */}
          <div className="footer-brand">
            <div style={{ marginBottom: '16px' }}>
              <img src="/logo-378.webp" alt="Hishobkr" width={378} height={126} style={{ height: '36px', width: 'auto', display: 'block' }} />
            </div>
            <p>
              A cloud-based restaurant POS for Indian dining, cafés, and QSRs. Take orders, send KOTs, and settle bills on connected devices.
            </p>
            <div style={{ display: 'flex', flexDirection: 'column', gap: '8px', fontSize: '0.85rem', color: 'var(--text-muted)' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                <MapPin size={14} style={{ color: 'var(--brand-primary)' }} />
                <span>Pune, Maharashtra, India</span>
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                <Mail size={14} style={{ color: 'var(--brand-primary)' }} />
                <a href={`mailto:${SUPPORT_EMAIL}`} style={{ color: 'inherit' }}>{SUPPORT_EMAIL}</a>
              </div>
            </div>
          </div>

          {/* Product Col */}
          <div>
            <h3 className="footer-heading">Product</h3>
            <ul className="footer-links">
              <li>
                <a href="#features" onClick={(e) => handleSection(e, 'features')}>
                  Features &amp; Capabilities
                </a>
              </li>
              <li>
                <a href="#pricing" onClick={(e) => handleSection(e, 'pricing')}>
                  Pricing Plans
                </a>
              </li>
              <li>
                <a href="#faq" onClick={(e) => handleSection(e, 'faq')}>
                  FAQ
                </a>
              </li>
            </ul>
          </div>

          {/* Legal Col */}
          <div>
            <h3 className="footer-heading">Legal</h3>
            <ul className="footer-links">
              <li>
                <a href="/privacy-policy" onClick={(e) => handleLink(e, '/privacy-policy')}>
                  Privacy Policy
                </a>
              </li>
              <li>
                <a href="/data-deletion" onClick={(e) => handleLink(e, '/data-deletion')}>
                  Account &amp; Data Deletion
                </a>
              </li>
              <li>
                <a href="/terms" onClick={(e) => handleLink(e, '/terms')}>
                  Terms of Service
                </a>
              </li>
              <li>
                <a href="/refund-policy" onClick={(e) => handleLink(e, '/refund-policy')}>
                  Refund Policy
                </a>
              </li>
            </ul>
          </div>

          {/* Connect Col */}
          <div>
            <h3 className="footer-heading">Connect</h3>
            <ul className="footer-links">
              {WHATSAPP_NUMBER ? (
                <li>
                  <a
                    href={`https://wa.me/${WHATSAPP_NUMBER}?text=Hi%20Hishobkr%2C%20I%20would%20like%20to%20speak%20with%20a%20product%20specialist.`}
                    target="_blank"
                    rel="noopener noreferrer"
                    style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', color: 'var(--brand-primary)', fontWeight: 600 }}
                  >
                    <MessageCircle size={16} /> WhatsApp Support
                  </a>
                </li>
              ) : (
                <li>
                  <a
                    href={`mailto:${SUPPORT_EMAIL}`}
                    style={{ display: 'inline-flex', alignItems: 'center', gap: '6px', color: 'var(--brand-primary)', fontWeight: 600 }}
                  >
                    <Mail size={16} /> Email Support
                  </a>
                </li>
              )}
              <li>
                <span style={{ fontSize: '0.85rem', color: 'var(--text-muted)' }}>
                  Monday &ndash; Sunday: 9 AM &ndash; 11 PM IST
                </span>
              </li>
            </ul>
          </div>
        </div>

        {/* Footer Bottom */}
        <div className="footer-bottom">
          <div>
            &copy; {new Date().getFullYear()} Hishobkr Technologies India. All rights reserved. Made by <a href="https://nexorytechnologies.com/" style={{ textDecoration: 'underline' }}>Nexory Technologies</a>.
          </div>
          <div style={{ display: 'flex', gap: '20px' }}>
            <a href="/privacy-policy" onClick={(e) => handleLink(e, '/privacy-policy')} style={{ color: 'var(--text-dim)' }}>
              Privacy
            </a>
            <a href="/data-deletion" onClick={(e) => handleLink(e, '/data-deletion')} style={{ color: 'var(--text-dim)' }}>
              Data Deletion
            </a>
            <a href="/terms" onClick={(e) => handleLink(e, '/terms')} style={{ color: 'var(--text-dim)' }}>
              Terms
            </a>
          </div>
        </div>
      </div>
    </footer>
  );
};
