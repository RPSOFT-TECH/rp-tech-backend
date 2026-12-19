import type { ReactNode } from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { ShieldAlert } from 'lucide-react';
import { useSesion } from '@/contexts/useSesion';
import type { RolUsuario } from '@/types/sinot';
import { VistaCargando, VistaError } from '@/components/ui/EstadoVista';
import { ROLES_ASISTENCIA, tienePermisoRol } from './permisos';

export function GuardAsistencia({
  rolesPermitidos = ROLES_ASISTENCIA,
  children,
}: {
  rolesPermitidos?: RolUsuario[];
  children: ReactNode;
}) {
  const { usuario, cargando, error, recargar } = useSesion();
  const location = useLocation();

  if (cargando) {
    return <VistaCargando mensaje="Verificando permisos de Asistencia..." />;
  }
  if (error || !usuario) {
    return <VistaError mensaje={error ?? 'Sesión no disponible.'} onReintentar={recargar} />;
  }
  if (!ROLES_ASISTENCIA.includes(usuario.rol)) {
    return (
      <Navigate
        to="/sin-acceso"
        replace
        state={{
          desde: location.pathname,
          motivo: 'Tu rol no tiene acceso al módulo Asistencia.',
        }}
      />
    );
  }
  if (!tienePermisoRol(usuario.rol, rolesPermitidos)) {
    return (
      <div
        className="rounded-xl border border-amber-300 bg-amber-50 p-6 text-amber-950"
        role="alert"
      >
        <div className="flex items-start gap-3">
          <ShieldAlert className="mt-0.5 size-5 shrink-0 text-amber-700" aria-hidden="true" />
          <div>
            <h2 className="text-base font-bold">Sección restringida a Gerencia</h2>
            <p className="mt-1 text-sm">
              Tu rol actual ({usuario.rol}) no tiene permiso para acceder a esta vista de
              Asistencia.
            </p>
          </div>
        </div>
      </div>
    );
  }

  return <>{children}</>;
}
