output "alb_dns_name" {
  description = "DNS name of the Lambda ALB"
  value       = aws_lb.main.dns_name
}

output "alb_arn" {
  description = "ARN of the Lambda ALB"
  value       = aws_lb.main.arn
}

output "alb_zone_id" {
  description = "Hosted zone ID of the Lambda ALB (for Route53 alias records)"
  value       = aws_lb.main.zone_id
}
