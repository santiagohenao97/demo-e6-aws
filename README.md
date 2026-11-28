# Plantilla · desplegar, comprobar y revertir en AWS

Un recorrido completo de punta a punta, listo para copiar a tu proyecto:

```
 tu código ──git tag v1.4.0──► GitHub Actions ──► imagen en ECR ──► servidor EC2 ──► comprobación real
                                  (publicar)          :v1.4.0         (desplegar)        ├─ pasa  → se queda
                                                                                         └─ falla → vuelve a la última verificada
 Terraform crea el servidor y guarda su estado en S3, con permisos que dicen quién puede tocarlo.
```

La app de ejemplo es **reservas-canchas** (la misma del curso). Trae tres versiones etiquetadas:

| Etiqueta | Qué es | Qué pasa al desplegarla |
|---|---|---|
| `v1.4.0` | La versión estable | Pasa la comprobación |
| `v1.5.0` | Falla controlada: renombró `DB_PATH` a `DATABASE_PATH` | `/salud` responde 200, pero **reservar da 500**. Se revierte sola |
| `v1.5.1` | La corrección | Acepta los dos nombres. Pasa la comprobación |

## Qué hay en cada carpeta

```
demo-e6-aws/
├── app/  tests/  Dockerfile    ← TU aplicación. Lo que se convierte en imagen
├── base/                       ← UNA vez por proyecto: bucket del estado, repositorio ECR, rol de GitHub
│   └── terraform.tfvars        ← EL archivo de configuración del proyecto
├── infra/                      ← el servidor. Su estado vive en S3
├── modules/servidor-docker/    ← EC2 + grupo de seguridad + permisos de la máquina
├── despliegue/                 ← lo que corre DENTRO del servidor en cada despliegue
│   ├── contenedor.conf         ← puerto, volumen y ruta de salud de TU contenedor
│   ├── contenedor.env          ← variables de entorno de TU contenedor (sin secretos)
│   ├── comprobacion.sh         ← TU prueba real: ¿esta versión hace su trabajo?
│   └── desplegar.sh            ← bajar, arrancar, comprobar, revertir (no se edita)
├── .github/workflows/
│   ├── publicar.yml            ← al empujar una etiqueta v*: pruebas → imagen → ECR
│   └── desplegar.yml           ← a mano: elige versión → servidor → comprobación → reversión
└── scripts/revisar-cuenta.sh   ← revisa todo antes de empezar. Solo lee
```

Hay **dos capas con distinta vida**: `base/` se crea una vez y se queda (cuesta centavos al mes); `infra/` se crea y se destruye en cada práctica (el servidor cobra por hora).

---

## 0. Antes de empezar

Necesitas Terraform 1.11 o más, la CLI de AWS, `gh` (CLI de GitHub) con sesión iniciada y una cuenta de AWS con permisos para EC2, IAM, S3 y ECR.

**En cada terminal nueva**, elige tu perfil de AWS y comprueba quién eres:

```bash
export AWS_PROFILE=<tu-perfil>
aws sts get-caller-identity          # muestra cuenta y usuario. Si falla, nada de lo que sigue funciona
```

Si tu perfil es SSO, la sesión dura pocas horas: `aws sso login --profile <tu-perfil>` **justo antes** de trabajar o de una demostración.

## 1. Revisar la cuenta (no crea nada)

```bash
bash scripts/revisar-cuenta.sh
```

Revisa herramientas, credenciales, red por defecto, que `t3.micro` exista en tu zona, permisos (con un ensayo que no crea nada y con el simulador de IAM) y si ya hay algo encendido. **Si algo sale en rojo, arréglalo antes de seguir.** Esta revisión evita las sorpresas de permisos en plena demostración.

## 2. Crear la base (una vez)

Edita `base/terraform.tfvars`. Es el único archivo de configuración del proyecto:

```hcl
proyecto             = "reservas-canchas"        # nombra bucket, ECR, roles y etiquetas
region               = "us-east-2"
repositorio_github   = "tu-usuario/tu-repo"
sujeto_github        = "repo:tu-usuario@123/tu-repo@456"   # ver abajo
entorno              = "demostracion"
crear_proveedor_oidc = true                      # false si tu cuenta ya tiene el de GitHub
```

Dos valores se consultan con un comando:

```bash
# ¿Tu cuenta ya tiene el proveedor OIDC de GitHub? (solo puede haber uno por cuenta)
aws iam list-open-id-connect-providers           # si aparece token.actions.githubusercontent.com → false

# ¿Cómo se presenta tu repositorio ante AWS?
gh api repos/<tu-usuario>/<tu-repo>/actions/oidc/customization/sub --jq .sub_claim_prefix
```

El segundo trae los **números de identificación** de tu usuario y tu repositorio. Si alguien borra el repo y crea otro con el mismo nombre, tiene otros números y no entra. Si usas solo el nombre, GitHub firma con los números y AWS rechaza el token con `Not authorized to perform sts:AssumeRoleWithWebIdentity`.

Luego:

```bash
terraform -chdir=base init
terraform -chdir=base plan        # debe decir: Plan: 11 to add, 0 to change, 0 to destroy
terraform -chdir=base apply
terraform -chdir=base output
```

**`-chdir=base`** le dice a Terraform en qué carpeta trabajar: `terraform -chdir=base plan` es lo mismo que `cd base && terraform plan && cd ..`. Este repositorio tiene dos carpetas de Terraform con estados distintos (`base/` e `infra/`); con `-chdir` todos los comandos salen desde la raíz y siempre queda claro cuál estás tocando. Va antes del subcomando.

### Qué hace `init`

`init` prepara la carpeta antes de cualquier otro comando. Mira lo que deja en `base/.terraform/` y en `infra/.terraform/`:

```
.terraform/
├── providers/registry.terraform.io/hashicorp/aws/6.x.x/…/terraform-provider-aws   ← un programa
├── modules/modules.json       ← dónde está cada módulo que usa la carpeta (solo en infra/)
└── terraform.tfstate          ← en infra/: la DIRECCIÓN del estado en S3. No es el estado
```

- **Descarga los proveedores.** Terraform no sabe hablar con AWS; el **proveedor** sí. Es un programa aparte que traduce cada bloque `resource "aws_instance"` en llamadas a la API de AWS (`RunInstances`, `CreateSecurityGroup`…). Cambiar de nube es cambiar de proveedor: el ciclo `init → plan → apply` es el mismo.
- **Ubica los módulos.** `module "servidor" { source = "../modules/servidor-docker" }` queda anotado en `modules.json`. Si el módulo viniera de internet, aquí se descargaría.
- **Fija versiones en `.terraform.lock.hcl`.** Ese archivo **sí** va al repositorio: garantiza que todos usen la misma versión del proveedor.
- **Conecta el estado.** En `infra/`, `init` configura el backend S3 (paso 3).

`.terraform/` no se sube al repositorio: se regenera con `init`.

### Qué crea la base

| Recurso | Para qué | Decisión de seguridad |
|---|---|---|
| Bucket S3 `<proyecto>-tfstate-<cuenta>` | Guarda el estado de `infra/` | Versionado, cifrado, privado y con **política de acceso** (abajo) |
| Repositorio ECR `<proyecto>` | Guarda las imágenes | **Etiquetas inmutables**: `v1.4.0` siempre es la misma imagen |
| Rol `<proyecto>-github-despliegue` | Lo asume GitHub Actions | Sin claves: OIDC, credenciales de 1 hora, solo desde tu repo y tu entorno |

El estado de `base/` es **local** (`base/terraform.tfstate`): no puede guardarse en un bucket que todavía no existe. No lo borres ni lo subas al repositorio.

## 3. El estado en S3 y quién puede tocarlo

Genera los dos archivos que conectan `infra/` con la base (no se copian a mano):

```bash
terraform -chdir=base output -raw backend_hcl > infra/backend.hcl        # dónde vive el estado
terraform -chdir=base output -raw base_tfvars > infra/base.auto.tfvars   # proyecto, región, entorno
terraform -chdir=infra init -backend-config=backend.hcl
```

`init` debe decir `Successfully configured the backend "s3"!`. Desde ahora el estado de `infra/` vive en `s3://<bucket>/infra/terraform.tfstate` y no en tu equipo.

**Antes de editar o mover este estado, lee su política** en `base/main.tf` (bloque `data "aws_iam_policy_document" "estado"`). Ahí está escrito quién puede tocarlo:

| Regla | Efecto |
|---|---|
| `SoloConexionCifrada` | Niega cualquier acceso sin TLS |
| `SoloAdministradoresDelEstado` | Niega **todo** a quien no esté en la lista, aunque sea administrador de la cuenta. La lista: quien creó la base, la cuenta raíz y lo que agregues en `administradores_estado` |
| Versionado | Cada `apply` deja una versión del archivo: se puede revisar qué cambió y recuperar la anterior |
| Bloqueo (`use_lockfile`) | Mientras alguien hace `plan` o `apply` existe `terraform.tfstate.tflock` y nadie más puede escribir |

#### Cómo leer la política

Cada `statement` es una regla con estas partes:

```hcl
statement {
  sid       = "SoloConexionCifrada"      # nombre de la regla. Solo sirve para leerla
  effect    = "Deny"                     # Allow (permite) o Deny (niega)
  actions   = ["s3:*"]                   # qué operaciones (aquí: todas las de S3)
  resources = [bucket, "bucket/*"]       # sobre qué: el bucket y cada archivo dentro
  principals {                           # a quién (aquí: a cualquiera)
    type        = "*"
    identifiers = ["*"]
  }
  condition {                            # cuándo aplica la regla
    test     = "Bool"                    # el operador: Bool, StringEquals, ArnNotLike…
    variable = "aws:SecureTransport"     # un dato que AWS calcula en cada petición
    values   = ["false"]                 # el valor contra el que se compara
  }
}
```

Se lee: *"niega cualquier operación sobre el bucket a cualquiera, **cuando** la conexión no es HTTPS"*. La segunda regla cambia la condición por `ArnNotLike` sobre `aws:PrincipalArn` (el ARN de quien pide): *"niega todo a quien **no** esté en la lista"*.

Por qué la lista se escribe con `Deny` y no con `Allow`: AWS niega todo por defecto, un `Allow` deja pasar y **un `Deny` gana siempre**. Un administrador ya tiene un `Allow` a todo en su propio usuario; dentro de la misma cuenta eso basta para leer el bucket. Una política que solo dijera "permito a estas personas" no dejaría afuera a nadie. Solo un `Deny` lo hace.

El rol de GitHub Actions **no** está en la lista: el flujo despliega versiones, no cambia infraestructura. Compruébalo:

```bash
terraform -chdir=base output administradores_estado
aws s3api list-object-versions --bucket <bucket> --prefix infra/ \
  --query 'Versions[].[LastModified,Size,IsLatest]' --output table
```

## 4. Conectar GitHub (una vez)

Los flujos no tienen ningún dato de tu cuenta escrito en el código: lo leen de variables del repositorio.

```bash
REPO=<tu-usuario>/<tu-repo>
gh api -X PUT repos/$REPO/environments/demostracion          # el rol solo confía en este entorno
gh variable set AWS_ROLE_ARN    --repo $REPO --body "$(terraform -chdir=base output -raw rol_github)"
gh variable set ECR_REPOSITORIO --repo $REPO --body "$(terraform -chdir=base output -raw ecr_repositorio)"
gh variable set AWS_REGION      --repo $REPO --body us-east-2
gh variable set PROYECTO        --repo $REPO --body reservas-canchas
gh variable set ENTORNO         --repo $REPO --body demostracion
gh variable list --repo $REPO
```

## 5. Crear el servidor

```bash
terraform -chdir=infra plan  -var "acceso_cidr=$(curl -s https://checkip.amazonaws.com)/32"
terraform -chdir=infra apply -var "acceso_cidr=$(curl -s https://checkip.amazonaws.com)/32"
terraform -chdir=infra output                                   # url e id_instancia
```

El plan debe decir `6 to add, 0 to change, 0 to destroy` y mostrar `Acquiring state lock` / `Releasing state lock`: es el bloqueo en S3. Crea una instancia `t3.micro`, su grupo de seguridad (puerto 80 **solo para tu IP**, sin SSH) y su rol: hablar con SSM y **bajar** imágenes de **tu** repositorio ECR, nada más. La máquina arranca solo con Docker: **ninguna versión de la app**. Esa llega con el primer despliegue.

## 6. Publicar una versión

Las etiquetas `v1.4.0`, `v1.5.0` y `v1.5.1` **ya vienen en el repositorio**: no las crees de nuevo (`git tag v1.4.0` respondería `fatal: tag 'v1.4.0' already exists`). Lo que falta es que el flujo `publicar` corra para esa versión. Revisa si ya hay una ejecución:

```bash
gh run list --workflow=publicar.yml --limit 5
```

Si no hay ninguna ejecución verde de `v1.4.0`, lánzala a mano:

```bash
gh workflow run publicar.yml -f version=v1.4.0
```

Y síguela:

```bash
gh run watch
```

**Lo que dispara el flujo es empujar una etiqueta, no cada commit** (`on: push: tags: ["v*"]` en `publicar.yml`). No todo commit es una versión; la etiqueta es la decisión explícita de publicar y le da nombre a la imagen. Para una versión **nueva** (por ejemplo `v1.5.2`, después de hacer commit de tus cambios) el camino es crear y empujar la etiqueta:

```bash
git tag v1.5.2
```

```bash
git push origin v1.5.2
```

Nunca muevas ni borres una etiqueta ya publicada: quien la haya bajado o desplegado se quedaría con otra versión bajo el mismo nombre.

El flujo `publicar` corre las pruebas unitarias, construye la imagen y la sube a ECR con la etiqueta `v1.4.0`. Si esa etiqueta ya existe, no la vuelve a construir: las etiquetas son inmutables. El resumen de la ejecución deja el commit, la imagen y su huella (digest).

## 7. Desplegar, comprobar y revertir

```bash
gh workflow run desplegar.yml -f version=v1.4.0
gh run watch
```

El flujo busca el servidor por sus etiquetas, espera a que SSM lo vea y le envía la carpeta `despliegue/`. En el servidor, `desplegar.sh`:

```
── Antes          versión activa, última verificada, versión pedida
── 1. Bajar       si la imagen no existe, NO toca nada de lo que corre
── 2. Arrancar    y comprobar: /salud y luego comprobacion.sh (una reserva real)
── 3. Si falla    muestra los registros del contenedor
── 4. Revertir    a la ÚLTIMA VERSIÓN VERIFICADA y la comprueba de nuevo
── Después        versión activa, contenedor y los últimos 5 movimientos del historial
```

Pregúntale al servicio qué versión corre:

```bash
curl http://<ip>/salud
```

### El ensayo del Encuentro 6

| # | Comando | Qué deberías ver |
|---|---|---|
| 1 | `-f version=v1.4.0` | `desplegada v1.4.0 (verificada con una operación real)` |
| 2 | `curl -X POST http://<ip>/reservas -H 'Content-Type: application/json' -d '{"cancha":1,"hora":"10:00","nombre":"Camila"}'` | Un dato "de un usuario" |
| 3 | `-f version=v1.5.0` | Salud 200, reserva **500**, `KeyError('DATABASE_PATH')`, `revertida a v1.4.0`. El flujo queda en rojo |
| 4 | `curl http://<ip>/reservas` | Camila sigue ahí: el volumen sobrevivió |
| 5 | `-f version=v1.5.0 -f comprobacion=solo-salud` | `desplegada v1.5.0 (solo salud…)`. El flujo queda en **verde**… y reservar da 500 |
| 6 | `-f version=v1.4.0` | Recuperación a mano: volver es desplegar la etiqueta anterior |
| 7 | `-f version=v9.9.9` | Falla antes de tocar el servidor: no está en ECR |
| 8 | `-f version=v1.5.1` | La corrección hacia adelante: verificada |

Lo que el paso 5 enseña: **una sonda de salud que solo pregunta "¿estás vivo?" deja pasar una versión que no hace su trabajo.** La comprobación debe responder una pregunta precisa con una operación real.

### Qué estrategia usa y cuáles no

Usa **recrear con reversión automática**: para el contenedor viejo, arranca el nuevo, lo comprueba y revierte si falla. Hay unos segundos sin servicio y se revierte a lo último **verificado**, no a lo último desplegado.

| Estrategia | Cómo funciona | Cuándo conviene | Qué necesitaría aquí |
|---|---|---|---|
| Por tandas (rolling) | Reemplaza servidores de a uno | Varios servidores detrás de un balanceador | Más de un servidor y un balanceador |
| Azul-verde | Levanta la nueva al lado, comprueba y cambia el tráfico de golpe | Volver atrás en segundos | Un proxy o balanceador que cambie de destino |
| Canario | Manda un porcentaje pequeño a la nueva y observa | Mucho tráfico; fallas que solo aparecen con uso real | Balanceador con pesos y métricas (Encuentro 8) |

## 8. Lo que la reversión NO resuelve

- **Datos.** Revertir el contenedor no revierte los datos. Si `v1.5.0` hubiera cambiado el esquema de la base de datos, `v1.4.0` podría no leerlos. Antes de prometer una reversión completa, pregunta qué escribe la versión nueva.
- **Configuración acoplada.** `contenedor.env` se envía en cada despliegue. Si cambias una variable para la versión nueva, la reversión arranca la vieja con la configuración nueva.
- **Conectividad.** Si el servidor no responde por red, SSM o ECR, el flujo falla **antes** de comprobar la versión. Distingue "la versión falló" (pasos 2 y 3) de "no pude llegar" (encontrar servidor, SSM, bajar imagen): no cambies reglas de red por un problema de la aplicación.

## 9. Limpiar

```bash
terraform -chdir=infra destroy -var "acceso_cidr=$(curl -s https://checkip.amazonaws.com)/32"
```

La base se queda (estado, imágenes, rol). Al final del curso, para borrarla también:

```bash
terraform -chdir=base apply   -var permitir_borrar_estado=true -target=aws_s3_bucket.estado
terraform -chdir=base destroy -var permitir_borrar_estado=true
```

**Nunca borres `base/terraform.tfstate`** mientras exista la base: sin él, Terraform no recuerda lo que creó.

---

## Llevarlo a tu proyecto

1. En GitHub, **Use this template** → crea tu repositorio.
2. Reemplaza `app/`, `tests/` y `Dockerfile` por tu aplicación. Debe correr en un contenedor y escuchar en un puerto.
3. Ajusta `despliegue/`:
   - `contenedor.conf`: puerto interno, carpeta de datos (o vacío) y ruta de salud.
   - `contenedor.env`: las variables que necesita tu app. **Sin secretos.**
   - `comprobacion.sh`: **la operación real** que demuestra que tu versión funciona. Sale con 0 solo si funcionó.
4. Edita `base/terraform.tfvars` (paso 2) y sigue los pasos 1 a 7.

No necesitas tocar `desplegar.sh`, los flujos ni el módulo.

Para escribir `comprobacion.sh` con un agente, el agente `release-engineer` de [estudia-devops-tools](https://github.com/santiagohenao97/estudia-devops-tools) sigue los cinco pasos del encuentro: pide solo la comprobación, la lee contigo, la hace fallar a propósito, prueba una versión rota controlada y escribe qué no comprueba. Si aún no despliegas en una nube, lo practica en local con Docker.

## Qué se verificó

Probado de principio a fin el 27 de noviembre de 2026 en una cuenta real (`us-east-2`, red por defecto), con Terraform 1.17.2 y el proveedor `aws` 6.x:

- `base`: 11 recursos en ~1 minuto. `infra` (apply): 6 recursos en ~30 s. `destroy`: ~45 s.
- `publicar`: `v1.4.0`, `v1.5.0` y `v1.5.1` en ECR desde etiquetas de git, con pruebas unitarias antes de construir.
- `desplegar`: los 8 pasos del ensayo, con los resultados de la tabla. La reserva de Camila sobrevivió a cuatro cambios de versión.
- Simulador de IAM con la política real del bucket: el rol de GitHub recibe `explicitDeny` sobre el estado; el administrador, `allowed`.
- Cada `apply` dejó una versión nueva de `infra/terraform.tfstate` en S3.

## Qué NO demuestra

- Un solo servidor, sin balanceador, sin HTTPS y con unos segundos sin servicio en cada cambio.
- La aprobación manual antes de desplegar (reglas de protección del entorno en GitHub): está el entorno, falta la regla.
- Secretos: aquí no hay. Irían en SSM Parameter Store o Secrets Manager (Encuentro 7).
- Terraform corriendo desde GitHub Actions: aquí solo lo corre una persona con acceso al estado.
