# Puesta en marcha

Tres piezas:

| Pieza | Dónde | Coste orientativo |
|---|---|---|
| Base de datos y acceso de usuarios | Supabase (ya creado) | Plan gratuito |
| Aplicación web | Vercel | Plan gratuito (Hobby) |
| Importador (worker) | GitHub Actions (repositorio público) | Gratis |

Las claves **secretas** (la contraseña de la base de datos) se pegan solo en el panel de cada servicio, nunca en el chat ni en el código.

## 1. Cuentas de usuario

La aplicación no tiene registro público: las cuentas las crea un administrador.

1. En Supabase, abre **Authentication → Users → Add user → Create new user**.
2. Escribe el email y una contraseña, y marca **Auto Confirm User**.
3. Pide a Claude que añada ese email al equipo con el rol que corresponda (admin, editor, comercial o lector).
4. Recomendado: en **Authentication → Sign In / Providers**, desactiva que cualquiera pueda registrarse por su cuenta.

## 2. Aplicación web en Vercel

> **Producción está en Vercel, no en Railway.** Comprobado el 05-11-2026: Vercel publica un estado
> de confirmación en cada push al repositorio (proyecto `kuorum-s-projects/market-intelligence`) y
> el último, sobre `main`, es correcto. De Railway solo queda un despliegue del 19-10-2026 que
> **falló** y no se repitió; no hay `railway.json`, `nixpacks.toml` ni `Procfile` en el repositorio.
> Si aún existe un proyecto de Railway conectado a este repo, conviene desconectarlo para que no
> vuelva a publicar estados de despliegue engañosos.


1. En vercel.com: **Add New → Project** e importa el repositorio `Market-Intelligence-`.
2. En **Environment Variables** añade estas dos claves. Son públicas; la seguridad la ponen las políticas de la base de datos.
   - `NEXT_PUBLIC_SUPABASE_URL` = `https://wzpfswvhpbjvwezccfyx.supabase.co`
   - `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` = la clave «publishable» de Supabase (**Project Settings → API Keys**)
3. Pulsa **Deploy**. Cuando termine, abre la URL que te da Vercel y entra con tu cuenta.

> **Región:** `vercel.json` fija las funciones en `dub1` (Dublín), junto a la base de datos de Supabase
> (`eu-west-1`, Irlanda). Si la base de datos cambia de región, cambia también esta.

## 3. Importador en GitHub Actions

El importador descarga los datos abiertos, los normaliza y los guarda. Se ejecuta en GitHub Actions (`.github/workflows/importador.yml`), sin servidor propio:

- **Cada noche** actualiza toda Galicia y procesa las importaciones pendientes.
- **Al pedir una importación** desde la pantalla **Importaciones**, la web lo lanza en el momento (si tiene el token del paso 2).
- **A mano**: GitHub → pestaña **Actions** → «Importador» → **Run workflow**.

### Paso 1 · Conexión con la base de datos (obligatorio)

1. En Supabase pulsa **Connect**, elige **Session pooler** y copia la cadena. Sustituye `[YOUR-PASSWORD]` por la contraseña de la base de datos.
2. En GitHub, en el repositorio: **Settings → Secrets and variables → Actions → New repository secret**.
   - Name: `DATABASE_URL`
   - Secret: la cadena del punto 1. Pégala solo ahí, nunca en el chat.
3. Prueba: pestaña **Actions** → «Importador» → **Run workflow**. En unos minutos debe terminar en verde.

### Paso 2 · Arranque inmediato desde la web (opcional)

Sin este paso, lo que pidas en **Importaciones** se procesa en la ejecución nocturna.

1. En GitHub: foto de perfil → **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**.
   - Repository access: **Only select repositories** → `Market-Intelligence-`.
   - Permissions → Repository permissions → **Actions: Read and write**. Nada más.
   - Caducidad: la que prefieras (al caducar, vuelve a crear uno).
2. En Vercel, proyecto **market-intelligence** → **Settings → Environment Variables** → añade `GITHUB_DISPATCH_TOKEN` (tipo **Secret**) con ese token, en Production.
3. **Deployments → Redeploy** para que la web lo use.

### Si una fuente cambia de dirección o deja de responder

El importador avisa solo: la pantalla **Importaciones** marca en rojo cualquier importación que lleve más de un día en curso, y el worker la cancela tras 12 fallos de red seguidos (ADR-0009).

Si la fuente simplemente cambió de URL, no hace falta tocar el código: añade la nueva dirección como variable del repositorio en **Settings → Secrets and variables → Actions → Variables**.

| Variable | Fuente |
|---|---|
| `RED_CSV_URL` | Rexistro de Entidades Deportivas (Xunta) |
| `OSM_EXTRACT_BASE_URL` | Extractos provinciales de OpenStreetMap |
| `CARTOCIUDAD_URL` | Geocodificador CartoCiudad (IGN) |

Después, en **Importaciones**, cancela la importación atascada y pide una nueva.

La conexión con Supabase va cifrada (TLS). Para verificar además el certificado del servidor, añade el certificado de Supabase (**Project Settings → Database → SSL Configuration**) como secreto `DATABASE_CA_CERT` y pásalo en el workflow.

Alternativa: `Dockerfile.worker` permite ejecutar el importador como proceso continuo en cualquier servicio de contenedores.
