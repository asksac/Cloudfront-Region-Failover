variable "name" {
  description = "Name prefix for ALB resources"
  type        = string
}

variable "s3_website_endpoint" {
  description = "S3 static website hosting endpoint domain name"
  type        = string
}

variable "s3_bucket_name" {
  description = "Name of the target S3 bucket (used to construct the virtual hosted-style domain for Host header rewrite)"
  type        = string
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}
