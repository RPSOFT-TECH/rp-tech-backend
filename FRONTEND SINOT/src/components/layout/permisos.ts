import type { RolUsuario } from '@/types/sinot';

export const ROLES_ASISTENCIA: RolUsuario[] = ['superadmin', 'gerente', 'coordinador'];
export const ROLES_GERENCIA: RolUsuario[] = ['superadmin', 'gerente'];

export function tienePermisoRol(rol: RolUsuario, permitidos: RolUsuario[]): boolean {
  return permitidos.includes(rol);
}
