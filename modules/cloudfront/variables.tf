variable "primary_origin_domain" {
  description = "Domain name for primary origin (S3 Route53 record)"
  type        = string
}

variable "secondary_origin_domain" {
  description = "Domain name for secondary origin (Lambda Route53 record)"
  type        = string
}

variable "failover_status_codes" {
  description = "HTTP status codes triggering failover"
  type        = list(number)
  default     = [404]
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}
