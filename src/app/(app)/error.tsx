"use client"; // Los límites de error tienen que ser componentes de cliente.
// Pantalla de error para todas las páginas de la app. Sustituye a la genérica de Next.js («This page couldn't load»)
// y mantiene la barra lateral, así se puede reintentar o ir a otra sección sin perder el sitio.
import { useEffect } from "react";
import Link from "next/link";

export default function AppError({ error, retry }: { error: unknown; retry: () => void }) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  const digest = error instanceof Error ? (error as Error & { digest?: string }).digest : undefined;

  return (
    <main className="mx-auto grid min-h-[60dvh] max-w-[480px] place-items-center px-4 py-10">
      <div>
        <h1 className="text-[20px] font-semibold">Esta página no se ha podido cargar</h1>
        <p className="mt-2 text-ink-soft">
          Suele ser algo puntual. Prueba otra vez; si sigue fallando, vuelve al directorio.
        </p>
        <div className="mt-5 flex flex-wrap gap-2">
          <button type="button" className="btn-primary" onClick={() => retry()}>
            Reintentar
          </button>
          <Link href="/directorio" className="btn-secondary">
            Ir al directorio
          </Link>
        </div>
        {digest && <p className="mt-4 text-[12px] text-ink-faint">Código del error: {digest}</p>}
      </div>
    </main>
  );
}
