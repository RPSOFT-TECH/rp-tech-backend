import { Navigate, Route, Routes, useLocation } from 'react-router-dom';
import { BrowserRouter } from 'react-router-dom';
import { ConfiguracionPage } from '@/pages/ConfiguracionPage';
import { BandejaDiaPage } from '@/pages/BandejaDiaPage';
import { HistorialPage } from '@/pages/HistorialPage';
import { MemorandumsPage } from '@/pages/MemorandumsPage';
import { WhatsAppPage } from '@/pages/WhatsAppPage';
import { GuardAsistencia } from '@/components/layout/GuardAsistencia';
import { LayoutPrincipal } from '@/components/layout/LayoutPrincipal';
import { InicioSesionPage } from '@/pages/InicioSesionPage';
import { useSesion } from '@/contexts/useSesion';
import { VistaCargando, VistaError } from '@/components/ui/EstadoVista';

function SinAccesoPage() {
  const location = useLocation();
  const mensaje =
    (location.state as { motivo?: string } | null)?.motivo ??
    'Tu rol no tiene permiso para acceder al módulo Asistencia.';

  return (
    <section className="rounded-xl border border-amber-300 bg-amber-50 p-6" role="alert">
      <h1 className="text-lg font-bold text-amber-950">Acceso no disponible</h1>
      <p className="mt-1 text-sm text-amber-900">{mensaje}</p>
    </section>
  );
}

function RutasAsistencia() {
  return (
    <Routes>
      <Route element={<LayoutPrincipal />}>
        <Route index element={<Navigate to="/asistencia" replace />} />
        <Route
          path="/asistencia"
          element={
            <GuardAsistencia>
              <BandejaDiaPage />
            </GuardAsistencia>
          }
        />
        <Route
          path="/asistencia/memorandums"
          element={
            <GuardAsistencia>
              <MemorandumsPage />
            </GuardAsistencia>
          }
        />
        <Route
          path="/asistencia/historial"
          element={
            <GuardAsistencia>
              <HistorialPage />
            </GuardAsistencia>
          }
        />
        <Route
          path="/asistencia/whatsapp"
          element={
            <GuardAsistencia>
              <WhatsAppPage />
            </GuardAsistencia>
          }
        />
        <Route
          path="/asistencia/configuracion"
          element={
            <GuardAsistencia rolesPermitidos={['superadmin', 'gerente']}>
              <ConfiguracionPage />
            </GuardAsistencia>
          }
        />
        <Route path="/sin-acceso" element={<SinAccesoPage />} />
        <Route path="*" element={<Navigate to="/asistencia" replace />} />
      </Route>
    </Routes>
  );
}

function AplicacionSesion() {
  const { usuario, cargando, error, recargar } = useSesion();
  if (cargando) return <VistaCargando mensaje="Verificando sesión..." />;
  if (error) return <VistaError mensaje={error} onReintentar={() => void recargar()} />;
  if (!usuario) return <InicioSesionPage />;
  return <RutasAsistencia />;
}

export function App() {
  return (
    <BrowserRouter>
      <AplicacionSesion />
    </BrowserRouter>
  );
}
