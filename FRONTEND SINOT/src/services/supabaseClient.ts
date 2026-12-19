import { createClient, type SupabaseClient } from '@supabase/supabase-js';

let clienteCache: SupabaseClient | null = null;

export function obtenerSupabase(): SupabaseClient {
  if (clienteCache) return clienteCache;
  const url = import.meta.env.VITE_SUPABASE_URL;
  const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY;
  if (!url || !anonKey) {
    throw new Error('Faltan VITE_SUPABASE_URL y VITE_SUPABASE_ANON_KEY en el entorno.');
  }
  clienteCache = createClient(url, anonKey);
  return clienteCache;
}
