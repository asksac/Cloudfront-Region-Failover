# -----------------------------------------------------------------------------
# Root Module - CloudFront Region Failover
# Orchestrates child modules for multi-region failover architecture
# -----------------------------------------------------------------------------

# Look up the Route53 hosted zone
data "aws_route53_zone" "this" {
  name = var.hosted_zone_name
}

# -----------------------------------------------------------------------------
# ALB - Two regions (in front of S3 website endpoints)
# Creates custom VPC, VPC interface endpoint for S3, and ALB in each region
# Must be instantiated before S3 modules because S3 bucket policy depends on
# vpc_endpoint_id from the ALB module
# -----------------------------------------------------------------------------

module "alb_east" {
  source = "./modules/alb"

  name                = "${var.project_name}-alb-east"
  s3_website_endpoint = module.s3_east.website_endpoint
  s3_bucket_name      = "${var.project_name}-s3-east"
  tags                = var.tags
}

module "alb_west" {
  source = "./modules/alb"

  providers = {
    aws = aws.us_west_1
  }

  name                = "${var.project_name}-alb-west"
  s3_website_endpoint = module.s3_west.website_endpoint
  s3_bucket_name      = "${var.project_name}-s3-west"
  tags                = var.tags
}

# -----------------------------------------------------------------------------
# S3 Static Site - Two regions
# Depends on ALB modules for vpc_endpoint_id used in bucket policy
# -----------------------------------------------------------------------------

module "s3_east" {
  source = "./modules/s3-static-site"

  bucket_name     = "${var.project_name}-s3-east"
  region_name     = "us-east-1"
  vpc_endpoint_id = module.alb_east.vpc_endpoint_id
  tags            = var.tags
}

module "s3_west" {
  source = "./modules/s3-static-site"

  providers = {
    aws = aws.us_west_1
  }

  bucket_name     = "${var.project_name}-s3-west"
  region_name     = "us-west-1"
  vpc_endpoint_id = module.alb_west.vpc_endpoint_id
  tags            = var.tags
}

# -----------------------------------------------------------------------------
# Lambda Function - Two regions
# -----------------------------------------------------------------------------

module "lambda_east" {
  source = "./modules/lambda-function"

  function_name = "${var.project_name}-lambda-east"
  tags          = var.tags
}

module "lambda_west" {
  source = "./modules/lambda-function"

  providers = {
    aws = aws.us_west_1
  }

  function_name = "${var.project_name}-lambda-west"
  tags          = var.tags
}

# -----------------------------------------------------------------------------
# Lambda ALB - Two regions (in front of Lambda functions)
# Creates custom VPC and ALB with Lambda integration in each region
# Must be instantiated after Lambda function modules because Lambda ALB needs
# the Lambda function ARN
# -----------------------------------------------------------------------------

module "lambda_alb_east" {
  source = "./modules/lambda-alb"

  name                = "${var.project_name}-lambda-alb-east"
  lambda_function_arn = module.lambda_east.function_arn
  tags                = var.tags
}

module "lambda_alb_west" {
  source = "./modules/lambda-alb"

  providers = {
    aws = aws.us_west_1
  }

  name                = "${var.project_name}-lambda-alb-west"
  lambda_function_arn = module.lambda_west.function_arn
  tags                = var.tags
}

# -----------------------------------------------------------------------------
# Route53 Failover - ALB endpoints (HTTP health checks)
# -----------------------------------------------------------------------------

module "route53_s3" {
  source = "./modules/route53-failover"

  zone_id            = data.aws_route53_zone.this.zone_id
  record_name        = "s3-origin.${var.hosted_zone_name}"
  primary_endpoint   = module.alb_east.alb_dns_name
  secondary_endpoint = module.alb_west.alb_dns_name
  health_check_type  = "HTTP"
  tags               = var.tags
}

# -----------------------------------------------------------------------------
# Route53 Failover - Lambda ALB endpoints (HTTP health checks)
# -----------------------------------------------------------------------------

module "route53_lambda" {
  source = "./modules/route53-failover"

  zone_id            = data.aws_route53_zone.this.zone_id
  record_name        = "lambda-origin.${var.hosted_zone_name}"
  primary_endpoint   = module.lambda_alb_east.alb_dns_name
  secondary_endpoint = module.lambda_alb_west.alb_dns_name
  health_check_type  = "HTTP"
  tags               = var.tags
}

# -----------------------------------------------------------------------------
# CloudFront Distribution with Origin Group failover
# -----------------------------------------------------------------------------

module "cloudfront" {
  source = "./modules/cloudfront"

  primary_origin_domain   = module.route53_s3.dns_name
  secondary_origin_domain = module.route53_lambda.dns_name

  failover_status_codes = [404]
  tags                    = var.tags
}
