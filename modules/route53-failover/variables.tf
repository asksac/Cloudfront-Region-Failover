variable "zone_id" {
  description = "Route53 hosted zone ID"
  type        = string
}

variable "record_name" {
  description = "DNS record name (e.g., s3-origin.example.com)"
  type        = string
}

variable "primary_endpoint" {
  description = "Primary endpoint URL/domain for health check"
  type        = string
}

variable "secondary_endpoint" {
  description = "Secondary endpoint URL/domain for health check"
  type        = string
}

variable "health_check_path" {
  description = "Path for health check"
  type        = string
  default     = "/"
}

variable "health_check_type" {
  description = "Health check type: HTTP or HTTPS"
  type        = string
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}
