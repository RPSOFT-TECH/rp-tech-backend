import React from 'react';
import ReactDOM from 'react-dom/client';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { App } from '@/App';
import { SesionProvider } from '@/contexts/SesionContext';
import './index.css';

const queryClient = new QueryClient();

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <QueryClientProvider client={queryClient}>
      <SesionProvider>
        <App />
      </SesionProvider>
    </QueryClientProvider>
  </React.StrictMode>,
);
