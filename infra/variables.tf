# proyecto, region y entorno llegan en base.auto.tfvars, que se genera desde base/.
# tipo_instancia está en terraform.tfvars. acceso_cidr se pasa en el comando (-var).

variable "proyecto" {
  description = "Nombre corto del proyecto (de base/)."
  type        = string
}

variable "region" {
  description = "Región de AWS (de base/)."
  type        = string
}

variable "entorno" {
  description = "Entorno (de base/)."
  type        = string
}

variable "tipo_instancia" {
  description = "Tamaño de la instancia."
  type        = string
}

variable "acceso_cidr" {
  description = "Tu IP pública con /32: -var \"acceso_cidr=$(curl -s https://checkip.amazonaws.com)/32\""
  type        = string
}
