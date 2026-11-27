# Un servidor con Docker listo para recibir versiones. Terraform crea la MÁQUINA;
# qué versión de la app corre ahí lo decide el flujo de despliegue (GitHub Actions + SSM).

data "aws_region" "actual" {}

data "aws_vpc" "por_defecto" {
  default = true
}

data "aws_subnets" "zona" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.por_defecto.id]
  }
  filter {
    name   = "availability-zone"
    values = ["${data.aws_region.actual.region}${var.zona}"]
  }
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

# ─── Red: solo HTTP desde tu IP. Sin SSH: se administra por SSM. ───
resource "aws_security_group" "acceso" {
  name_prefix = "${var.nombre}-"
  description = "HTTP al servicio ${var.nombre}"
  vpc_id      = data.aws_vpc.por_defecto.id

  ingress {
    description = "HTTP solo desde el origen permitido"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.acceso_cidr]
  }

  egress {
    description = "Salida: paquetes, ECR y SSM"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ─── Identidad de la máquina: hablar con SSM y BAJAR imágenes de UN repositorio. ───
data "aws_iam_policy_document" "confianza_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "servidor" {
  name               = "${var.nombre}-${var.entorno}-servidor"
  assume_role_policy = data.aws_iam_policy_document.confianza_ec2.json
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.servidor.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "leer_imagenes" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability"]
    resources = [var.ecr_repositorio_arn]
  }
}

resource "aws_iam_role_policy" "leer_imagenes" {
  name   = "leer-imagenes"
  role   = aws_iam_role.servidor.id
  policy = data.aws_iam_policy_document.leer_imagenes.json
}

resource "aws_iam_instance_profile" "servidor" {
  name = aws_iam_role.servidor.name
  role = aws_iam_role.servidor.name
}

# ─── La máquina ───
resource "aws_instance" "servidor" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.tipo_instancia
  subnet_id                   = sort(data.aws_subnets.zona.ids)[0]
  vpc_security_group_ids      = [aws_security_group.acceso.id]
  iam_instance_profile        = aws_iam_instance_profile.servidor.name
  associate_public_ip_address = true

  # Solo instala Docker. No trae ninguna versión de la app: esa llega con el primer despliegue.
  user_data                   = file("${path.module}/user_data.sh")
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required"
  }
  root_block_device {
    volume_size = 8
    volume_type = "gp3"
    encrypted   = true
  }

  tags = {
    Name = "${var.nombre}-${var.entorno}"
  }
}
