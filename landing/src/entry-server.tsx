import React from 'react';
import { renderToString } from 'react-dom/server';
import { RouterProvider } from './router';
import { App } from './App';

export const render = (path: string): string =>
  renderToString(
    <React.StrictMode>
      <RouterProvider ssrPath={path}>
        <App />
      </RouterProvider>
    </React.StrictMode>,
  );
