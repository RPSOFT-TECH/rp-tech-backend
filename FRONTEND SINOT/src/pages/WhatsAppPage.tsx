import {
  SeccionMensajesWhatsApp,
  ConfiguracionWhatsApp,
} from '@/components/sinot/WhatsAppPendiente';

export function WhatsAppPage() {
  return (
    <div className="space-y-5">
      <header>
        <h1 className="text-lg font-bold tracking-tight text-slate-950">WhatsApp</h1>
        <p className="text-xs text-slate-600">
          Cola de mensajes, historial auditado y plantillas de aviso, advertencia, memorándum y
          corrección.
        </p>
      </header>

      <section className="rounded-xl border border-dashed border-slate-300 bg-white p-3">
        <SeccionMensajesWhatsApp />
      </section>

      <section className="rounded-xl border border-dashed border-slate-300 bg-white p-3">
        <ConfiguracionWhatsApp />
      </section>
    </div>
  );
}
