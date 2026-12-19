import { act, cleanup, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import type { ReactNode } from 'react';
import { App } from '@/App';
import { BandejaDiaPage } from '@/pages/BandejaDiaPage';
import { ConfiguracionPage } from '@/pages/ConfiguracionPage';
import { MemorandumsPage } from '@/pages/MemorandumsPage';
import { SesionProvider } from '@/contexts/SesionContext';
import {
  cambiarUsuarioMock,
  guardarConfiguracionSinot,
  obtenerBandejaDia,
  obtenerHistorialPersona,
  obtenerSesionActual,
  reiniciarMocks,
} from '@/services/sinotService';
import { hoyLimaISO, periodoSemanaLima, rangoSemanaLima } from '@/utils/fechaLima';

async function renderAs(userId: string, page: ReactNode) {
  await cambiarUsuarioMock(userId);
  const usuario = await obtenerSesionActual();
  return render(<SesionProvider usuarioInicial={usuario}>{page}</SesionProvider>);
}

describe('Módulo Asistencia', () => {
  beforeEach(() => {
    reiniciarMocks();
  });

  afterEach(() => {
    cleanup();
  });

  it('protege las rutas del módulo para roles sin acceso', async () => {
    await cambiarUsuarioMock('u-tecnico');
    const usuario = await obtenerSesionActual();
    render(
      <SesionProvider usuarioInicial={usuario}>
        <App />
      </SesionProvider>,
    );

    expect(await screen.findByText('Acceso no disponible')).toBeInTheDocument();
    expect(screen.queryByRole('navigation', { name: 'Menú Asistencia' })).not.toBeInTheDocument();
  });

  it('muestra la Bandeja con las marcaciones ficticias y decide una tardanza', async () => {
    const user = userEvent.setup();
    await renderAs('u-coordinador', <BandejaDiaPage />);

    expect(await screen.findAllByText(/Persona Demo 02/)).not.toHaveLength(0);
    expect(await screen.findAllByText('08:51:00')).not.toHaveLength(0);
    await user.click(screen.getByRole('button', { name: 'Autorizado' }));

    const dialog = screen.getByRole('dialog', { name: 'Autorizar tardanza' });
    await user.selectOptions(within(dialog).getByLabelText('Motivo'), 'mot-dec-1');
    await user.click(within(dialog).getByRole('button', { name: 'Confirmar decisión' }));

    expect(await screen.findByText('La decisión quedó registrada.')).toBeInTheDocument();
    expect(await screen.findAllByText('Autorizado')).not.toHaveLength(0);
  });

  it('ofrece los tipos de novedad aceptados y solicita la hora de llegada en cliente', async () => {
    const user = userEvent.setup();
    await renderAs('u-coordinador', <BandejaDiaPage />);
    await user.click(await screen.findByRole('button', { name: 'Registrar novedad' }));

    const tipo = screen.getByLabelText('Tipo');
    expect(
      within(tipo)
        .getAllByRole('option')
        .map((opcion) => (opcion as HTMLOptionElement).value)
        .sort(),
    ).toEqual(
      ['falta', 'permiso', 'vacaciones', 'licencia', 'feriado', 'ingreso_en_cliente'].sort(),
    );

    expect(screen.getByLabelText('Hora de llegada al cliente')).toBeRequired();
    expect(screen.getByLabelText('Hora límite del cliente (opcional)')).not.toBeRequired();
  });

  it('incluye 15 personas con tardanza o por decidir en los datos del día', async () => {
    await cambiarUsuarioMock('u-coordinador');
    const bandeja = await obtenerBandejaDia(hoyLimaISO());
    const tardanzasRealesOPendientes = bandeja.tardanzas.filter(
      (tardanza) =>
        tardanza.tramo !== 'a_tiempo' &&
        tardanza.estado !== 'anulada' &&
        tardanza.estado !== 'no_autorizada',
    );

    expect(tardanzasRealesOPendientes).toHaveLength(15);
  });

  it('permite validar un memorándum Por validar', async () => {
    const user = userEvent.setup();
    await renderAs('u-gerente', <MemorandumsPage />);

    expect(await screen.findAllByText('MEM-2026-0007')).not.toHaveLength(0);
    await user.click(await screen.findByRole('button', { name: 'Validar' }));
    const dialog = screen.getByRole('dialog', { name: 'Validar memorándum' });
    await user.click(within(dialog).getByRole('button', { name: 'Confirmar' }));

    expect(
      await screen.findByText('Memorándum validado. Ya puede imprimirse.'),
    ).toBeInTheDocument();
    await user.click(screen.getByRole('tab', { name: 'Por imprimir' }));
    expect(await screen.findAllByText('MEM-2026-0007')).not.toHaveLength(0);
  });

  it('muestra acciones de memorándum solo según estado y rol', async () => {
    const user = userEvent.setup();
    await renderAs('u-gerente', <MemorandumsPage />);
    await screen.findByRole('button', { name: /MEM-2026-0007/ });

    expect(await screen.findByRole('button', { name: 'Validar' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Anular' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Registrar impresión' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Registrar entrega' })).not.toBeInTheDocument();

    await user.click(screen.getByRole('tab', { name: 'Por imprimir' }));
    expect(await screen.findByRole('button', { name: 'Registrar impresión' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Anular' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Validar' })).not.toBeInTheDocument();

    await user.click(screen.getByRole('tab', { name: 'Impresos' }));
    expect(await screen.findByRole('button', { name: 'Registrar entrega' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Anular' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Registrar impresión' })).not.toBeInTheDocument();

    await user.click(screen.getByRole('tab', { name: 'Entregados' }));
    expect(await screen.findByRole('button', { name: 'Firme' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Sin efecto' })).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: /MEM-2026-0003/ }));
    await waitFor(() => {
      expect(screen.queryByRole('button', { name: 'Firme' })).not.toBeInTheDocument();
      expect(screen.queryByRole('button', { name: 'Sin efecto' })).not.toBeInTheDocument();
    });

    await cambiarUsuarioMock('u-coordinador');
    cleanup();
    await renderAs('u-coordinador', <MemorandumsPage />);
    await screen.findByRole('button', { name: /MEM-2026-0007/ });
    expect(screen.queryByRole('button', { name: 'Validar' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Anular' })).not.toBeInTheDocument();
    await user.click(screen.getByRole('tab', { name: 'Entregados' }));
    await screen.findByRole('button', { name: /MEM-2026-0004/ });
    expect(screen.queryByRole('button', { name: 'Firme' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Sin efecto' })).not.toBeInTheDocument();
  });

  it('oculta el mensaje de éxito al cambiar de memorándum', async () => {
    const user = userEvent.setup();
    await renderAs('u-coordinador', <MemorandumsPage />);
    await screen.findByRole('button', { name: /MEM-2026-0007/ });
    await user.click(screen.getByRole('tab', { name: 'Entregados' }));
    await user.click(await screen.findByRole('button', { name: /MEM-2026-0004/ }));
    await user.click(await screen.findByRole('button', { name: 'Registrar explicación' }));
    await user.type(screen.getByLabelText('Texto de la explicación'), 'Descargo de prueba.');
    await user.click(screen.getByRole('button', { name: 'Guardar explicación' }));

    expect(await screen.findByText('Explicación registrada.')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: /MEM-2026-0003/ }));
    await waitFor(() => {
      expect(screen.queryByText('Explicación registrada.')).not.toBeInTheDocument();
    });
  });

  it('exige testigo si la persona se negó a firmar la entrega', async () => {
    const user = userEvent.setup();
    await renderAs('u-coordinador', <MemorandumsPage />);
    await screen.findAllByText('MEM-2026-0007');
    await user.click(screen.getByRole('tab', { name: 'Impresos' }));
    await user.click(await screen.findByRole('button', { name: /MEM-2026-0005/ }));
    await user.click(screen.getByRole('button', { name: 'Registrar entrega' }));
    await user.click(screen.getByRole('checkbox', { name: 'El trabajador se negó a firmar' }));
    await user.click(screen.getByRole('button', { name: 'Guardar entrega' }));
    const testigoInput = screen.getByLabelText('Testigo (obligatorio)');
    expect(testigoInput).toBeRequired();
    await user.type(testigoInput, 'Testigo Demo');
    await user.click(screen.getByRole('button', { name: 'Guardar entrega' }));

    expect(await screen.findByText('Entrega registrada.')).toBeInTheDocument();
  });

  it('confirma los cambios del formulario de Configuración', async () => {
    const user = userEvent.setup();
    await cambiarUsuarioMock('u-gerente');
    const usuario = await obtenerSesionActual();
    await act(async () => {
      render(
        <SesionProvider usuarioInicial={usuario}>
          <ConfiguracionPage />
        </SesionProvider>,
      );
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
    const segundaVez = await screen.findByLabelText('Acción para 2.ª');
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Guardar configuración' })).toBeEnabled();
    });
    await user.selectOptions(segundaVez, 'aviso');
    await user.click(screen.getByRole('button', { name: 'Guardar configuración' }));
    const dialog = await screen.findByRole('dialog', {
      name: 'Confirmar cambios de configuración',
    });
    await act(async () => {
      within(dialog).getByRole('button', { name: 'Guardar cambios' }).click();
      await new Promise((resolve) => setTimeout(resolve, 20));
    });
    expect(await screen.findByText('Configuración guardada.')).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Guardar configuración' })).toBeEnabled();
    });
  });

  it('calcula el periodo actual del historial según la configuración semanal', async () => {
    await cambiarUsuarioMock('u-gerente');
    await guardarConfiguracionSinot({
      periodo_conteo: 'semana',
      formato_numeracion: 'MEM-AAAA-NNNN',
      reglas: [],
    });

    const historial = await obtenerHistorialPersona('p-06');
    const { inicio, fin } = rangoSemanaLima(hoyLimaISO());
    const totalSemana = historial.tardanzas.filter(
      (tardanza) =>
        tardanza.fecha >= inicio &&
        tardanza.fecha <= fin &&
        tardanza.tramo !== 'a_tiempo' &&
        tardanza.estado !== 'anulada' &&
        tardanza.estado !== 'por_decidir' &&
        tardanza.estado !== 'no_autorizada',
    ).length;

    expect(historial.periodo_actual).toBe(periodoSemanaLima(hoyLimaISO()));
    expect(historial.conteo_periodo).toBe(totalSemana);
  });
});
