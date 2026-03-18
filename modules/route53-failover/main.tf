# Route53 Failover Module
# Creates health checks and failover routing records for primary/secondary endpoints

# --- Health Checks ---

resource "aws_route53_health_check" "primary" {
  fqdn              = var.primary_endpoint
  port              = var.health_check_type == "HTTPS" ? 443 : 80
  type              = var.health_check_type
  resource_path     = var.health_check_path
  failure_threshold = 3
  request_interval  = 30

  tags = merge(var.tags, {
    Name = "${var.record_name}-primary"
  })
}

resource "aws_route53_health_check" "secondary" {
  fqdn              = var.secondary_endpoint
  port              = var.health_check_type == "HTTPS" ? 443 : 80
  type              = var.health_check_type
  resource_path     = var.health_check_path
  failure_threshold = 3
  request_interval  = 30

  tags = merge(var.tags, {
    Name = "${var.record_name}-secondary"
  })
}

# --- Failover DNS Records ---

resource "aws_route53_record" "primary" {
  zone_id = var.zone_id
  name    = var.record_name
  type    = "CNAME"
  ttl     = 60

  set_identifier = "PRIMARY"

  failover_routing_policy {
    type = "PRIMARY"
  }

  health_check_id = aws_route53_health_check.primary.id
  records         = [var.primary_endpoint]
}

resource "aws_route53_record" "secondary" {
  zone_id = var.zone_id
  name    = var.record_name
  type    = "CNAME"
  ttl     = 60

  set_identifier = "SECONDARY"

  failover_routing_policy {
    type = "SECONDARY"
  }

  health_check_id = aws_route53_health_check.secondary.id
  records         = [var.secondary_endpoint]
}
