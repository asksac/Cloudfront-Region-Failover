resource "aws_cloudfront_distribution" "this" {
  enabled             = true
  default_root_object = "index.html"
  tags                = var.tags

  origin {
    domain_name = var.primary_origin_domain
    origin_id   = "s3-primary"

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  origin {
    domain_name = var.secondary_origin_domain
    origin_id   = "lambda-secondary"

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  origin_group {
    origin_id = "s3-lambda-failover-group"

    failover_criteria {
      status_codes = var.failover_status_codes
    }

    member {
      origin_id = "s3-primary"
    }

    member {
      origin_id = "lambda-secondary"
    }
  }

  default_cache_behavior {
    target_origin_id       = "s3-lambda-failover-group"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]

    forwarded_values {
      query_string = false

      cookies {
        forward = "none"
      }
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}
