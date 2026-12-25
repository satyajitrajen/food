import React from 'react';
import { createRoot, hydrateRoot } from 'react-dom/client';
import { RouterProvider } from './router';
import { App } from './App';
import './styles/app.css';
import './styles/polish.css';
import './styles/template.css';
import './styles/home.css';
import './console/console.css';

const app = (
  <React.StrictMode>
    <RouterProvider>
      <App />
    </RouterProvider>
  </React.StrictMode>
);

const root = document.getElementById('root')!;
const here = window.location.pathname.replace(/\/+$/, '') || '/';
// Prerendered page: attach to the existing HTML. Anything else starts from empty.
if (root.dataset.path === here && !window.location.hash) hydrateRoot(root, app);
else createRoot(root).render(app);
