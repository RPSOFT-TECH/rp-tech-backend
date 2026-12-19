import { useEffect, useState, type ReactNode } from 'react';
import {
  cambiarUsuarioMock,
  cerrarSesionSupabase,
  iniciarSesionSupabase,
  listarUsuariosPruebaMock,
  obtenerSesionActual,
  usarMocks,
} from '@/services/sinotService';
import { obtenerSupabase } from '@/services/supabaseClient';
import type { UsuarioSesion } from '@/types/sinot';
import { SesionContext } from '@/contexts/SesionStore';

export function SesionProvider({
  children,
  usuarioInicial,
}: {
  children: ReactNode;
  usuarioInicial?: UsuarioSesion;
}) {
  const [usuario, setUsuario] = useState<UsuarioSesion | null>(usuarioInicial ?? null);
  const [cargando, setCargando] = useState(!usuarioInicial);
  const [error, setError] = useState<string | null>(null);
  const [usuariosPrueba, setUsuariosPrueba] = useState<UsuarioSesion[]>([]);

  const recargar = async () => {
    setCargando(true);
    setError(null);
    try {
      const actual = await obtenerSesionActual();
      setUsuario(actual);
      if (usarMocks()) {
        setUsuariosPrueba(await listarUsuariosPruebaMock());
      }
    } catch (e) {
      const mensaje = e instanceof Error ? e.message : 'No se pudo cargar la sesión.';
      if (mensaje === 'No hay una sesión activa.') {
        setUsuario(null);
        setError(null);
      } else {
        setError(mensaje);
      }
    } finally {
      setCargando(false);
    }
  };

  useEffect(() => {
    if (usuarioInicial) return;
    void recargar();
  }, [usuarioInicial]);

  useEffect(() => {
    if (usarMocks()) return;
    const { data } = obtenerSupabase().auth.onAuthStateChange((evento) => {
      if (evento === 'SIGNED_OUT') {
        setUsuario(null);
        setError(null);
      }
    });
    return () => data.subscription.unsubscribe();
  }, []);

  const iniciarSesion = async (email: string, password: string) => {
    setCargando(true);
    setError(null);
    try {
      setUsuario(await iniciarSesionSupabase(email, password));
    } finally {
      setCargando(false);
    }
  };

  const cerrarSesion = async () => {
    if (usarMocks()) {
      setUsuario(null);
      return;
    }
    await cerrarSesionSupabase();
    setUsuario(null);
    setError(null);
  };

  const seleccionarUsuarioMock = async (id: string) => {
    const actualizado = await cambiarUsuarioMock(id);
    setUsuario(actualizado);
  };

  return (
    <SesionContext.Provider
      value={{
        usuario,
        cargando,
        error,
        usuariosPrueba,
        recargar,
        iniciarSesion,
        cerrarSesion,
        seleccionarUsuarioMock,
      }}
    >
      {children}
    </SesionContext.Provider>
  );
}
