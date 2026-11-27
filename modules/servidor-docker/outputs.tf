output "id_instancia" {
  value = aws_instance.servidor.id
}

output "ip_publica" {
  value = aws_instance.servidor.public_ip
}

output "url" {
  value = "http://${aws_instance.servidor.public_ip}"
}
