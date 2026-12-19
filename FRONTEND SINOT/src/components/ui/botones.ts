const botonBase =
  'inline-flex min-h-10 items-center justify-center gap-2 rounded-lg border px-3 py-2 text-sm font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-700 disabled:cursor-not-allowed disabled:border-slate-500 disabled:bg-slate-200 disabled:text-slate-700 disabled:hover:border-slate-500 disabled:hover:bg-slate-200 disabled:hover:text-slate-700';

export const botonPrimario = `${botonBase} border-blue-700 bg-blue-700 text-white hover:border-blue-800 hover:bg-blue-800`;
export const botonSecundario = `${botonBase} border-slate-400 bg-white text-slate-800 hover:bg-slate-100`;
export const botonPeligro = `${botonBase} border-rose-700 bg-rose-700 text-white hover:border-rose-800 hover:bg-rose-800`;
export const botonExito = `${botonBase} border-emerald-700 bg-emerald-700 text-white hover:border-emerald-800 hover:bg-emerald-800`;
