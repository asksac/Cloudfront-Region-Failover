output "dns_name" {
  description = "The Route53 failover DNS record FQDN"
  value       = aws_route53_record.primary.fqdn
}

output "primary_health_check_id" {
  description = "Health check ID for primary endpoint"
  value       = aws_route53_health_check.primary.id
}

output "secondary_health_check_id" {
  description = "Health check ID for secondary endpoint"
  value       = aws_route53_health_check.secondary.id
}
