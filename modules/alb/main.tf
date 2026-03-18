terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

# --- Data Sources ---

data "aws_region" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
}

# --- Custom VPC ---

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, {
    Name = "${var.name}-vpc"
  })
}

resource "aws_subnet" "az1" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.1.0/24"
  availability_zone = data.aws_availability_zones.available.names[0]

  tags = merge(var.tags, {
    Name = "${var.name}-subnet-az1"
  })
}

resource "aws_subnet" "az2" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = data.aws_availability_zones.available.names[1]

  tags = merge(var.tags, {
    Name = "${var.name}-subnet-az2"
  })
}

# --- Internet Gateway and Routing ---

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = merge(var.tags, {
    Name = "${var.name}-igw"
  })
}

resource "aws_route_table" "main" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = merge(var.tags, {
    Name = "${var.name}-rt"
  })
}

resource "aws_route_table_association" "az1" {
  subnet_id      = aws_subnet.az1.id
  route_table_id = aws_route_table.main.id
}

resource "aws_route_table_association" "az2" {
  subnet_id      = aws_subnet.az2.id
  route_table_id = aws_route_table.main.id
}

# --- Security Groups ---

resource "aws_security_group" "alb" {
  name        = "${var.name}-alb-sg"
  description = "Allow inbound HTTP on port 80"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = var.tags
}

resource "aws_security_group" "vpce" {
  name        = "${var.name}-vpce-sg"
  description = "Allow inbound HTTPS on port 443 from ALB security group"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "HTTPS from ALB"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = var.tags
}

# --- VPC Interface Endpoint for S3 ---

resource "aws_vpc_endpoint" "s3" {
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.${data.aws_region.current.name}.s3"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = false
  subnet_ids          = [aws_subnet.az1.id, aws_subnet.az2.id]
  security_group_ids  = [aws_security_group.vpce.id]

  tags = merge(var.tags, {
    Name = "${var.name}-s3-vpce"
  })
}

# --- Look up VPC Endpoint ENI Private IPs ---

data "aws_network_interface" "vpce_eni" {
  count = 2 # length(tolist(aws_vpc_endpoint.s3.network_interface_ids))
  id    = tolist(aws_vpc_endpoint.s3.network_interface_ids)[count.index]
}

# --- Application Load Balancer ---

resource "aws_lb" "main" {
  name               = "${var.name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = [aws_subnet.az1.id, aws_subnet.az2.id]

  tags = var.tags
}

# --- Target Group ---

resource "aws_lb_target_group" "s3" {
  name        = "${var.name}-tg"
  port        = 443
  protocol    = "HTTPS"
  target_type = "ip"
  vpc_id      = aws_vpc.main.id

  health_check {
    path                = "/"
    protocol            = "HTTPS"
    port                = "443"
    healthy_threshold   = 3
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200,307,405"
  }

  tags = var.tags
}

# --- Target Group Attachments (register VPC endpoint ENI private IPs) ---

resource "aws_lb_target_group_attachment" "s3" {
  count             = length(data.aws_network_interface.vpce_eni)
  target_group_arn  = aws_lb_target_group.s3.arn
  target_id         = data.aws_network_interface.vpce_eni[count.index].private_ip
  port              = 443
  #availability_zone = "all"
}

# --- Listener ---

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.s3.arn
  }

  tags = var.tags
}

# --- Listener Rule - Host Header Rewrite for S3 REST API ---
# Rewrites the Host header to the S3 bucket's virtual hosted-style domain
# so the S3 REST API correctly identifies the target bucket when receiving
# requests through the VPC interface endpoint.

resource "aws_lb_listener_rule" "host_header_rewrite" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 1

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.s3.arn
  }

  # use transform block to rewrite the host header
  transform {
    type = "host-header-rewrite"
    host_header_rewrite_config {
      rewrite {
          regex = "^(.+)$"
          replace = "${var.s3_bucket_name}.s3.${data.aws_region.current.name}.amazonaws.com"
      }
    }
  }

  transform {
    type = "url-rewrite"
    url_rewrite_config {
      rewrite {
        regex   = "^.*/$"
        replace = "/index.html"
      }
    }
  }

  condition {
    path_pattern {
      values = ["/*"]
    }
  }

  tags = var.tags
}
