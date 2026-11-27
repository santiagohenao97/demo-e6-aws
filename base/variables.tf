# Los valores están en terraform.tfvars, al lado.

variable "proyecto" {
  description = "Nombre corto del proyecto: nombra el bucket, el repositorio ECR, los roles y las etiquetas."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.proyecto))
    error_message = "Usa minúsculas, números y guiones (3 a 31 caracteres), empezando por letra."
  }
}

variable "region" {
  description = "Región de AWS."
  type        = string
}

variable "repositorio_github" {
  description = "Repositorio de GitHub (dueño/nombre) cuyas Actions pueden desplegar."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.repositorio_github))
    error_message = "Formato dueño/nombre, por ejemplo mi-usuario/mi-despliegue."
  }
}

variable "sujeto_github" {
  description = "Prefijo del 'sub' con que GitHub firma los tokens del repositorio (incluye ID inmutables)."
  type        = string

  validation {
    condition     = startswith(var.sujeto_github, "repo:") && !strcontains(var.sujeto_github, "*")
    error_message = "Debe empezar por repo: y no llevar comodines. Cópialo con: gh api repos/<dueño>/<repo>/actions/oidc/customization/sub --jq .sub_claim_prefix"
  }
}

variable "entorno" {
  description = "Entorno de GitHub desde el que se permite desplegar."
  type        = string
}

variable "crear_proveedor_oidc" {
  description = "false si la cuenta ya tiene el proveedor OIDC de GitHub (solo puede haber uno)."
  type        = bool
  default     = true
}

variable "administradores_estado" {
  description = "ARN extra (usuarios o roles) que pueden leer y escribir el estado. Quien crea la base ya está incluido."
  type        = list(string)
  default     = []
}

variable "permitir_borrar_estado" {
  description = "true solo para desmontar todo al final del curso."
  type        = bool
  default     = false
}
