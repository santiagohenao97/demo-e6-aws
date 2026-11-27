variable "nombre" {
  description = "Nombre base del servicio."
  type        = string
}

variable "entorno" {
  description = "Entorno (demostracion, pruebas...)."
  type        = string
}

variable "zona" {
  description = "Letra de la zona de disponibilidad. Si el tipo de instancia no existe allí, cambia la letra."
  type        = string
  default     = "a"
}

variable "tipo_instancia" {
  description = "Tamaño de la instancia. Limitado a tamaños pequeños para no generar costos por error."
  type        = string

  validation {
    condition     = contains(["t3.micro", "t3.small"], var.tipo_instancia)
    error_message = "Usa t3.micro o t3.small."
  }
}

variable "acceso_cidr" {
  description = "Desde dónde se puede abrir el servicio, por ejemplo tu IP con /32."
  type        = string

  validation {
    condition     = can(cidrhost(var.acceso_cidr, 0)) && var.acceso_cidr != "0.0.0.0/0"
    error_message = "Indica un CIDR válido y distinto de 0.0.0.0/0: el servicio no se abre a todo internet."
  }
}

variable "ecr_repositorio_arn" {
  description = "Repositorio del que la instancia puede bajar imágenes (y ningún otro)."
  type        = string
}
