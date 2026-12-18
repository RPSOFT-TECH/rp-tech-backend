import { useState } from 'react';
import { NavLink, Outlet } from 'react-router-dom';
import {
  CalendarCheck2,
  FileText,
  History,
  LogOut,
  Menu,
  Settings,
  UserCheck,
  X,
  MessageSquare,
} from 'lucide-react';
import { useSesion } from '@/contexts/useSesion';
import { ROLES_ASISTENCIA, ROLES_GERENCIA, tienePermisoRol } from './permisos';
import { usarMocks } from '@/services/sinotService';
import { botonSecundario } from '@/components/ui/botones';

const NAV_ITEMS = [
  {
    to: '/asistencia',
    label: 'Bandeja del día',
    icon: CalendarCheck2,
    end: true,
    roles: ROLES_ASISTENCIA,
  },
  {
    to: '/asistencia/whatsapp',
    label: 'WhatsApp',
    icon: MessageSquare,
    end: false,
    roles: ROLES_ASISTENCIA,
  },
  {
    to: '/asistencia/memorandums',
    label: 'Memorándums',
    icon: FileText,
    end: false,
    roles: ROLES_ASISTENCIA,
  },
  {
    to: '/asistencia/historial',
    label: 'Historial por persona',
    icon: History,
    end: false,
    roles: ROLES_ASISTENCIA,
  },
  {
    to: '/asistencia/configuracion',
    label: 'Configuración',
    icon: Settings,
    end: false,
    roles: ROLES_GERENCIA,
  },
];

export function LayoutPrincipal() {
  const { usuario, usuariosPrueba, seleccionarUsuarioMock, cerrarSesion } = useSesion();
  const [menuAbierto, setMenuAbierto] = useState(false);

  const visibleAsistencia = usuario ? tienePermisoRol(usuario.rol, ROLES_ASISTENCIA) : false;
  const itemsVisibles = usuario
    ? NAV_ITEMS.filter((item) => tienePermisoRol(usuario.rol, item.roles))
    : [];

  return (
    <div className="min-h-screen bg-slate-50 text-slate-900">
      <header className="sticky top-0 z-30 border-b border-slate-200 bg-white">
        <div className="mx-auto flex max-w-[1366px] items-center justify-between gap-3 px-4 py-2.5">
          <div className="flex items-center gap-2.5">
            <button
              type="button"
              onClick={() => setMenuAbierto((v) => !v)}
              aria-label={menuAbierto ? 'Cerrar menú' : 'Abrir menú'}
              className={`${botonSecundario} size-9 min-h-9 p-0 lg:hidden`}
            >
              {menuAbierto ? <X className="size-4" /> : <Menu className="size-4" />}
            </button>
            <div>
              <span className="text-sm font-bold tracking-tight text-slate-900">SINOT</span>
              <span className="ml-2 hidden text-xs text-slate-500 sm:inline">
                {usuario?.empresa_nombre ?? 'RP-TECH'}
              </span>
            </div>
          </div>

          <div className="flex items-center gap-3">
            {usarMocks() && usuariosPrueba.length > 0 && usuario && (
              <div className="flex items-center gap-1.5">
                <label
                  htmlFor="selector-rol-demo"
                  className="hidden text-xs font-medium text-slate-600 sm:inline"
                >
                  Rol demo:
                </label>
                <select
                  id="selector-rol-demo"
                  aria-label="Rol demo"
                  value={usuario.id}
                  onChange={(e) => void seleccionarUsuarioMock(e.target.value)}
                  className="h-8 w-40 max-w-[50vw] rounded-lg border border-slate-300 bg-slate-50 px-2 text-xs font-medium text-slate-800 sm:w-auto"
                >
                  {usuariosPrueba.map((u) => (
                    <option key={u.id} value={u.id}>
                      {u.rol} — {u.nombre_completo}
                    </option>
                  ))}
                </select>
              </div>
            )}
            {usuario && (
              <div className="hidden items-center gap-1.5 rounded-lg bg-slate-100 px-2.5 py-1 text-xs text-slate-700 md:flex">
                <UserCheck className="size-3.5 text-blue-700" aria-hidden="true" />
                <span className="font-semibold">{usuario.nombre_completo}</span>
                <span className="text-slate-500">({usuario.rol})</span>
              </div>
            )}
            {usuario && !usarMocks() && (
              <button
                type="button"
                onClick={() => void cerrarSesion()}
                className={`${botonSecundario} min-h-9 px-2.5 py-1.5`}
              >
                <LogOut className="size-4" aria-hidden="true" />
                <span className="hidden sm:inline">Cerrar sesión</span>
                <span className="sr-only sm:hidden">Cerrar sesión</span>
              </button>
            )}
          </div>
        </div>
      </header>

      <div className="mx-auto flex max-w-[1366px] flex-col gap-4 px-3 py-1 lg:flex-row lg:px-4">
        {visibleAsistencia && (
          <aside
            aria-label="Menú Asistencia"
            className={`${menuAbierto ? 'block' : 'hidden'} w-full shrink-0 lg:block lg:w-56`}
          >
            <div className="rounded-xl border border-slate-200 bg-white p-2">
              <p className="px-2.5 py-1.5 text-xs font-bold uppercase tracking-wider text-slate-500">
                Asistencia
              </p>
              <nav className="mt-1 flex flex-col gap-1">
                {itemsVisibles.map((item) => {
                  const Icon = item.icon;
                  return (
                    <NavLink
                      key={item.to}
                      to={item.to}
                      end={item.end}
                      onClick={() => setMenuAbierto(false)}
                      className={({ isActive }) =>
                        `flex min-h-10 items-center gap-2.5 rounded-lg px-2.5 py-2 text-sm font-medium transition-colors ${
                          isActive ? 'bg-blue-700 text-white' : 'text-slate-700 hover:bg-slate-100'
                        }`
                      }
                    >
                      <Icon className="size-4 shrink-0" aria-hidden="true" />
                      <span>{item.label}</span>
                    </NavLink>
                  );
                })}
              </nav>
            </div>
          </aside>
        )}

        <main className="min-w-0 flex-1">
          <Outlet />
        </main>
      </div>
    </div>
  );
}
