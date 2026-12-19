import { createContext } from 'react';
import type { UsuarioSesion } from '@/types/sinot';

export interface SesionContextValue {
  usuario: UsuarioSesion | null;
  cargando: boolean;
  error: string | null;
  usuariosPrueba: UsuarioSesion[];
  recargar: () => Promise<void>;
  iniciarSesion: (email: string, password: string) => Promise<void>;
  cerrarSesion: () => Promise<void>;
  seleccionarUsuarioMock: (id: string) => Promise<void>;
}

export const SesionContext = createContext<SesionContextValue | null>(null);
