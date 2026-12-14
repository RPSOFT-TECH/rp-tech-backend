import { useEffect, useState, type ReactNode } from 'react';
import {
  cambiarUsuarioMock,
  listarUsuariosPruebaMock,
  obtenerSesionActual,
  usarMocks,
} from '@/services/sinotService';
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
      setError(e instanceof Error ? e.message : 'No se pudo cargar la sesión.');
    } finally {
      setCargando(false);
    }
  };

  useEffect(() => {
    if (usuarioInicial) return;
    void recargar();
  }, [usuarioInicial]);

  const seleccionarUsuarioMock = async (id: string) => {
    const actualizado = await cambiarUsuarioMock(id);
    setUsuario(actualizado);
  };

  return (
    <SesionContext.Provider
      value={{ usuario, cargando, error, usuariosPrueba, recargar, seleccionarUsuarioMock }}
    >
      {children}
    </SesionContext.Provider>
  );
}
