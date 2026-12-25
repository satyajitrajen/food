import React, { createContext, useContext, useState, useEffect } from 'react';

export type RoutePath =
  | '/'
  | '/privacy-policy'
  | '/terms'
  | '/data-deletion'
  | '/refund-policy';

interface RouterContextType {
  currentPath: string;
  navigate: (path: RoutePath | string) => void;
}

const RouterContext = createContext<RouterContextType>({
  currentPath: '/',
  navigate: () => {},
});

export const RouterProvider: React.FC<{ children: React.ReactNode; ssrPath?: string }> = ({ children, ssrPath }) => {
  const getCleanPath = (): string => {
    // Prerendering: there is no window.
    if (ssrPath) return ssrPath;
    // Check hash first (e.g. #/privacy-policy or #privacy-policy) for static hosting compatibility
    const hash = window.location.hash.replace(/^#\/?/, '/');
    if (hash && hash !== '/') {
      return hash.startsWith('/') ? hash : `/${hash}`;
    }
    return window.location.pathname.replace(/(.)\/+$/, '$1') || '/';
  };

  const [currentPath, setCurrentPath] = useState<string>(getCleanPath());

  useEffect(() => {
    const handlePopState = () => {
      setCurrentPath(getCleanPath());
    };

    window.addEventListener('popstate', handlePopState);
    window.addEventListener('hashchange', handlePopState);
    return () => {
      window.removeEventListener('popstate', handlePopState);
      window.removeEventListener('hashchange', handlePopState);
    };
  }, []);

  const navigate = (path: RoutePath | string) => {
    // The owner console lives on one address, so sign-ins and payments stay together.
    if (path.startsWith('/console') && window.location.hostname === 'hishobkr.nexorytechnologies.com') {
      window.location.assign(`https://food.nexorytechnologies.com${path}`);
      return;
    }
    try {
      window.history.pushState({}, '', path);
    } catch {
      window.location.hash = path;
    }
    setCurrentPath(path);
    window.scrollTo({ top: 0, behavior: 'smooth' });
  };

  return (
    <RouterContext.Provider value={{ currentPath, navigate }}>
      {children}
    </RouterContext.Provider>
  );
};

export const useRouter = () => useContext(RouterContext);
