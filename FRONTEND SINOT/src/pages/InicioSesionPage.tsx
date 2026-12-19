import { useState, type FormEvent } from 'react';
import { LogIn } from 'lucide-react';
import { useSesion } from '@/contexts/useSesion';
import { botonPrimario } from '@/components/ui/botones';

const campo =
  'min-h-11 w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-700';

export function InicioSesionPage() {
  const { iniciarSesion, cargando } = useSesion();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);

  const enviar = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (cargando) return;
    setError(null);
    try {
      await iniciarSesion(email, password);
    } catch (e) {
      setPassword('');
      setError(e instanceof Error ? e.message : 'No se pudo iniciar sesión.');
    }
  };

  return (
    <main className="flex min-h-screen items-center justify-center bg-slate-50 px-4 py-8">
      <section className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-6 shadow-sm sm:p-8">
        <header className="mb-6">
          <p className="text-sm font-bold tracking-wide text-blue-800">SINOT · RP-TECH</p>
          <h1 className="mt-2 text-2xl font-bold tracking-tight text-slate-950">Iniciar sesión</h1>
          <p className="mt-2 text-sm text-slate-600">
            Ingresa con una cuenta habilitada en el proyecto Supabase configurado.
          </p>
        </header>

        <form className="space-y-4" onSubmit={(event) => void enviar(event)}>
          <div>
            <label
              htmlFor="correo-sesion"
              className="mb-1.5 block text-sm font-semibold text-slate-800"
            >
              Correo electrónico
            </label>
            <input
              id="correo-sesion"
              type="email"
              autoComplete="username"
              required
              value={email}
              onChange={(event) => setEmail(event.target.value)}
              className={campo}
            />
          </div>
          <div>
            <label
              htmlFor="clave-sesion"
              className="mb-1.5 block text-sm font-semibold text-slate-800"
            >
              Contraseña
            </label>
            <input
              id="clave-sesion"
              type="password"
              autoComplete="current-password"
              required
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              className={campo}
            />
          </div>
          {error && (
            <p
              className="rounded-lg border border-rose-200 bg-rose-50 px-3 py-2 text-sm text-rose-900"
              role="alert"
            >
              {error}
            </p>
          )}
          <button type="submit" className={`${botonPrimario} w-full`} disabled={cargando}>
            <LogIn className="size-4" aria-hidden="true" />
            {cargando ? 'Ingresando…' : 'Ingresar'}
          </button>
        </form>

        <p className="mt-5 text-xs leading-5 text-slate-500">
          La cuenta debe tener un perfil activo, un rol vigente y pertenecer a una empresa
          habilitada. No compartas tu contraseña con otras personas.
        </p>
      </section>
    </main>
  );
}
