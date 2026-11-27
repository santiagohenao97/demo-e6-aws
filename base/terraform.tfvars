# ─── TU PROYECTO ─── El único archivo de configuración que cambias para usar la plantilla.
# infra/ y GitHub reciben estos valores desde las salidas de esta capa: no los copies a mano.

# Nombre corto (minúsculas y guiones). Nombra el bucket del estado, el repositorio ECR,
# los roles y la etiqueta Proyecto de todo lo que se crea.
proyecto = "reservas-canchas"

region = "us-east-1"

# Tu repositorio en GitHub (dueño/nombre): solo sus Actions podrán desplegar.
repositorio_github = "santiagohenao97/demo-e6-aws"

# Entorno: también es el nombre del entorno de GitHub desde el que se despliega.
entorno = "demostracion"

# Una cuenta de AWS admite UN solo proveedor OIDC de GitHub. Compruébalo con:
#   aws iam list-open-id-connect-providers
# Si ya aparece token.actions.githubusercontent.com, pon false.
crear_proveedor_oidc = false
