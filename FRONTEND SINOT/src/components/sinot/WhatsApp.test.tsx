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

  it('aprueba, abre el enlace manual y registra el envío auditado', async () => {
    const user = userEvent.setup();
    render(<SeccionMensajesWhatsApp />);

    expect(await screen.findByText('Cola e historial de WhatsApp')).toBeInTheDocument();
    expect(screen.getByText(/Falta un teléfono válido para esta persona/i)).toBeInTheDocument();

    const tarjeta = screen.getByText(/Persona Demo 02/).closest('article');
    expect(tarjeta).not.toBeNull();
    await user.click(within(tarjeta as HTMLElement).getByRole('button', { name: 'Aprobar' }));

    const enlace = await within(tarjeta as HTMLElement).findByRole('link', {
      name: 'Abrir WhatsApp',
    });
    expect(enlace).toHaveAttribute('target', '_blank');
    expect(enlace).toHaveAttribute('href', expect.stringContaining('https://wa.me/51900000001'));
    expect(within(tarjeta as HTMLElement).getByText('Aprobado · por enviar')).toBeInTheDocument();

    await user.click(
      within(tarjeta as HTMLElement).getByRole('button', { name: 'Registrar como enviado' }),
    );
    await user.click(screen.getByRole('button', { name: 'Sí, ya fue enviado' }));

    expect(await within(tarjeta as HTMLElement).findByText('Enviado')).toBeInTheDocument();
    await waitFor(() => {
      expect(
        within(tarjeta as HTMLElement).getByText('Historial del mensaje (3)'),
      ).toBeInTheDocument();
    });
  });

  it('permite registrar un fallo de envío y reaprobar en modo revisión', async () => {
    const user = userEvent.setup();
    render(<SeccionMensajesWhatsApp />);

    expect(await screen.findByText('Cola e historial de WhatsApp')).toBeInTheDocument();
    const tarjeta = screen.getByText(/Persona Demo 05/).closest('article');
    expect(tarjeta).not.toBeNull();

    await user.click(
      within(tarjeta as HTMLElement).getByRole('button', { name: 'Registrar fallo' }),
    );
    await user.type(
      screen.getByLabelText(/Detalle \(máximo 500 caracteres\)/),
      'Número sin WhatsApp',
    );
    await user.click(screen.getByRole('button', { name: 'Guardar fallo' }));

    expect(await within(tarjeta as HTMLElement).findByText('Fallido')).toBeInTheDocument();
    expect(
      within(tarjeta as HTMLElement).getByText(/Detalle del fallo: Número sin WhatsApp/),
    ).toBeInTheDocument();
    expect(
      within(tarjeta as HTMLElement).getByRole('button', { name: 'Reaprobar y reintentar' }),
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
    expect(screen.queryByRole('link', { name: 'Abrir WhatsApp' })).not.toBeInTheDocument();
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
