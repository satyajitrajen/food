// Titles, descriptions and structured data for the prerendered pages.
// Keep prices in step with the pricing section.
export const site = {
  "url": "https://hishobkr.nexorytechnologies.com",
  "name": "Hishobkr",
  "image": "/share.png",
  // Built files to fetch early, by the start of their name: the fonts used at the top of the page.
  "preload": ["poppins-400-latin-v", "poppins-600-latin-v", "poppins-700-latin-v", "poppins-800-latin-v"]
}

const app = {
  "@context": "https://schema.org",
  "@type": "SoftwareApplication",
  "name": "Hishobkr",
  "url": "https://hishobkr.nexorytechnologies.com/",
  "applicationCategory": "BusinessApplication",
  "operatingSystem": "Android, iOS, Windows, Web",
  "description": "Restaurant POS and billing software for India: orders, KOTs, kitchen display, split payments and GST bills. ₹1,999 a year for up to 5 outlets, 7 days free.",
  "offers": [
    {
      "@type": "Offer",
      "name": "Yearly",
      "price": "1999",
      "priceCurrency": "INR"
    }
  ],
  "publisher": {
    "@type": "Organization",
    "name": "Nexory Technologies",
    "url": "https://nexorytechnologies.com/"
  }
}

export const pages = [
  {"path": "/", "file": "index.html", "title": "Hishobkr — Restaurant POS & Billing Software for India", "description": "Restaurant POS and billing software for India: orders, KOTs, kitchen display, split payments and GST bills. ₹1,999 a year for up to 5 outlets, 7 days free.", jsonLd: app},
  {"path": "/privacy-policy", "file": "privacy-policy.html", "title": "Privacy Policy — Hishobkr", "description": "What Hishobkr collects, how restaurant and customer data is stored, and how to ask for it to be deleted."},
  {"path": "/terms", "file": "terms.html", "title": "Terms of Service — Hishobkr", "description": "The terms for using the Hishobkr restaurant POS, including billing, renewals and connectivity."},
  {"path": "/refund-policy", "file": "refund-policy.html", "title": "Refund & Cancellation Policy — Hishobkr", "description": "How refunds and cancellations work for Hishobkr subscriptions."},
  {"path": "/data-deletion", "file": "data-deletion.html", "title": "Delete your data — Hishobkr", "description": "How to delete your Hishobkr account and data."},
  {"path": "/console", "file": "app.html", "title": "Hishobkr Console", "noindex": true, "shell": true},
]
