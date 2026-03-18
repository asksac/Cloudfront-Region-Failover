variable "bucket_name" {
  description = "Name of the S3 bucket"
  type        = string
}

variable "region_name" {
  description = "AWS region name (for display in index.html)"
  type        = string
}

variable "vpc_endpoint_id" {
  description = "VPC interface endpoint ID for S3 (used in bucket policy condition)"
  type        = string
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}
