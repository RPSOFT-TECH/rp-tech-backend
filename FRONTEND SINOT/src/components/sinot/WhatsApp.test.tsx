import { cleanup, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { BandejaDiaPage } from '@/pages/BandejaDiaPage';
import { WhatsAppPage } from '@/pages/WhatsAppPage';
import * as sinotService from '@/services/sinotService';
import { ConfiguracionWhatsApp, SeccionMensajesWhatsApp } from './WhatsAppPendiente';

describe('WhatsApp SINOT', () => {
  beforeEach(async () => {
    sinotService.reiniciarMocks();
    await sinotService.cambiarUsuarioMock('u-coordinador');
    vi.spyOn(sinotService, 'whatsappHabilitado').mockReturnValue(true);
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('no renderiza los componentes cuando whatsappHabilitado es falso', () => {
    vi.spyOn(sinotService, 'whatsappHabilitado').mockReturnValue(false);

    const { container: cola } = render(<SeccionMensajesWhatsApp />);
    const { container: config } = render(<ConfiguracionWhatsApp />);

    expect(cola).toBeEmptyDOMElement();
    expect(config).toBeEmptyDOMElement();
  });

  it('resalta en la Bandeja del día a las personas sin teléfono registrado', async () => {
    render(<BandejaDiaPage />);

    expect(await screen.findByText(/Personas sin teléfono registrado/)).toBeInTheDocument();
    const etiquetas = await screen.findAllByText('Sin teléfono');
    expect(etiquetas.length).toBeGreaterThan(0);

    const filaSinTelefono = screen
      .getAllByText(/Persona Demo 09/)
      .map((nodo) => nodo.closest('tr'))
      .find(Boolean);
    expect(filaSinTelefono).toBeDefined();
    expect(within(filaSinTelefono as HTMLElement).getByText('Sin teléfono')).toBeInTheDocument();
  });

  it('aprueba, prepara wa.me y registra el envío manual auditado', async () => {
    const user = userEvent.setup();
    render(<SeccionMensajesWhatsApp />);

    expect(await screen.findByText('Cola e historial de WhatsApp')).toBeInTheDocument();

    const tarjeta = screen.getByText(/Persona Demo 02/).closest('article');
    expect(tarjeta).not.toBeNull();
    expect(within(tarjeta as HTMLElement).getByText('Por aprobar')).toBeInTheDocument();

    await user.click(within(tarjeta as HTMLElement).getByRole('button', { name: 'Aprobar' }));

    expect(
      await within(tarjeta as HTMLElement).findByText('Aprobado · por enviar'),
    ).toBeInTheDocument();

    await user.click(within(tarjeta as HTMLElement).getByRole('button', { name: 'Preparar wa.me' }));
    expect(
      await screen.findByText('Enlace de WhatsApp preparado; el envío aún no se marca como realizado.'),
    ).toBeInTheDocument();

    await user.click(
      within(tarjeta as HTMLElement).getByRole('button', { name: 'Registrar como enviado' }),
    );
    await user.click(screen.getByRole('button', { name: 'Sí, ya fue enviado' }));

    expect(await within(tarjeta as HTMLElement).findByText('Enviado')).toBeInTheDocument();
    await waitFor(() => {
      expect(
        within(tarjeta as HTMLElement).getByText(/Historial del mensaje/),
      ).toBeInTheDocument();
    });
  });

  it('muestra todos los estados y deshabilita acciones sin teléfono válido', async () => {
    render(<SeccionMensajesWhatsApp />);

    expect(await screen.findByText('Cola e historial de WhatsApp')).toBeInTheDocument();

    const tarjeta = (nombre: RegExp) =>
      screen.getByText(nombre).closest('article') as HTMLElement | null;

    const sinTelefono = tarjeta(/Persona Demo 09/);
    expect(sinTelefono).not.toBeNull();
    expect(within(sinTelefono as HTMLElement).getAllByText('Sin teléfono').length).toBeGreaterThan(0);
    expect(within(sinTelefono as HTMLElement).getByRole('button', { name: 'Aprobar' })).toBeDisabled();

    const invalido = tarjeta(/Persona Demo 06/);
    expect(invalido).not.toBeNull();
    expect(within(invalido as HTMLElement).getAllByText('Teléfono inválido').length).toBeGreaterThan(0);
    expect(within(invalido as HTMLElement).getByText(/Motivo del fallo:/)).toBeInTheDocument();
    expect(
      within(invalido as HTMLElement).queryByRole('button', { name: 'Reintento único' }),
    ).not.toBeInTheDocument();

    const entregado = tarjeta(/Persona Demo 01 \(A tiempo\)/);
    expect(entregado).not.toBeNull();
    expect(within(entregado as HTMLElement).getByText('Entregado')).toBeInTheDocument();

    const leido = tarjeta(/Persona Demo 03/);
    expect(leido).not.toBeNull();
    expect(within(leido as HTMLElement).getByText('Leído')).toBeInTheDocument();

    const incierto = tarjeta(/Persona Demo 07/);
    expect(incierto).not.toBeNull();
    expect(
      within(incierto as HTMLElement).getByText(/Requiere verificación antes de reintentar/),
    ).toBeInTheDocument();
  });

  it('ofrece un único reintento en fallidos y lo habilita sin reenviar', async () => {
    const user = userEvent.setup();
    render(<SeccionMensajesWhatsApp />);

    expect(await screen.findByText('Cola e historial de WhatsApp')).toBeInTheDocument();
    const tarjeta = screen.getByText(/Persona Demo 04/).closest('article');
    expect(tarjeta).not.toBeNull();
    expect(within(tarjeta as HTMLElement).getByText('Fallido')).toBeInTheDocument();
    expect(within(tarjeta as HTMLElement).getByText(/Motivo del fallo:/)).toBeInTheDocument();

    await user.click(within(tarjeta as HTMLElement).getByRole('button', { name: 'Reintento único' }));

    expect(
      await within(tarjeta as HTMLElement).findByText('Aprobado · por enviar'),
    ).toBeInTheDocument();
    expect(
      within(tarjeta as HTMLElement).queryByRole('button', { name: 'Reintento único' }),
    ).not.toBeInTheDocument();
    expect(
      within(tarjeta as HTMLElement).getByRole('button', { name: 'Preparar wa.me' }),
    ).toBeInTheDocument();
  });

  it('mantiene el modo automático como seguimiento de solo lectura', async () => {
    const cola = await sinotService.listarMensajesWhatsApp({
      pagina: 0,
      estado: 'todos',
      tipo: 'todos',
    });
    vi.spyOn(sinotService, 'listarMensajesWhatsApp').mockResolvedValue({
      ...cola,
      modo_envio: 'automatico',
    });

    render(<SeccionMensajesWhatsApp />);

    expect(await screen.findByText(/Modo automático: seguimiento de estados/)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Aprobar' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Preparar wa.me' })).not.toBeInTheDocument();
  });

  it('edita las 4 plantillas base y rechaza variables no admitidas', async () => {
    const user = userEvent.setup();
    await sinotService.cambiarUsuarioMock('u-gerente');
    render(<ConfiguracionWhatsApp />);

    const aviso = await screen.findByLabelText('Aviso');
    expect(screen.getByLabelText('Advertencia')).toBeInTheDocument();
    expect(screen.getByLabelText('Memorándum')).toBeInTheDocument();
    expect(screen.getByLabelText('Corrección')).toBeInTheDocument();

    await user.clear(aviso);
    await user.paste('Hola {nombre}, tu asistencia se registró el {fecha}.');
    const tarjeta = aviso.closest('article');
    expect(tarjeta).not.toBeNull();
    await user.click(
      within(tarjeta as HTMLElement).getByRole('button', { name: 'Guardar plantilla' }),
    );
    expect(await screen.findByText('Plantilla de Aviso guardada.')).toBeInTheDocument();

    const avisoActualizado = await screen.findByLabelText('Aviso');
    await user.clear(avisoActualizado);
    await user.paste('Hola {variable_invalida}.');
    await user.click(
      within(tarjeta as HTMLElement).getByRole('button', { name: 'Guardar plantilla' }),
    );
    expect(
      await screen.findByText(/Variables no admitidas para Aviso: variable_invalida\./),
    ).toBeInTheDocument();
  });

  it('renderiza WhatsApp como página aparte en la ruta de asistencia', async () => {
    await sinotService.cambiarUsuarioMock('u-gerente');
    vi.spyOn(sinotService, 'whatsappHabilitado').mockReturnValue(true);

    render(<WhatsAppPage />);

    expect(await screen.findByText('WhatsApp')).toBeInTheDocument();
    expect(await screen.findByText('Cola e historial de WhatsApp')).toBeInTheDocument();
    expect(await screen.findByText('Plantillas de WhatsApp')).toBeInTheDocument();
  });
});
