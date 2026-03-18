output "cloudfront_distribution_domain_name" {
  description = "Domain name of the CloudFront distribution"
  value       = module.cloudfront.distribution_domain_name
}

output "cloudfront_distribution_id" {
  description = "ID of the CloudFront distribution"
  value       = module.cloudfront.distribution_id
}

output "s3_website_endpoint_east" {
  description = "S3 static website endpoint in us-east-1"
  value       = module.s3_east.website_endpoint
}

output "s3_website_endpoint_west" {
  description = "S3 static website endpoint in us-west-1"
  value       = module.s3_west.website_endpoint
}

output "lambda_function_url_east" {
  description = "Lambda function URL in us-east-1"
  value       = module.lambda_east.function_url
}

output "lambda_function_url_west" {
  description = "Lambda function URL in us-west-1"
  value       = module.lambda_west.function_url
}

output "alb_dns_name_east" {
  description = "ALB DNS name in us-east-1"
  value       = module.alb_east.alb_dns_name
}

output "alb_dns_name_west" {
  description = "ALB DNS name in us-west-1"
  value       = module.alb_west.alb_dns_name
}

output "lambda_alb_dns_name_east" {
  description = "Lambda ALB DNS name in us-east-1"
  value       = module.lambda_alb_east.alb_dns_name
}

output "lambda_alb_dns_name_west" {
  description = "Lambda ALB DNS name in us-west-1"
  value       = module.lambda_alb_west.alb_dns_name
}
