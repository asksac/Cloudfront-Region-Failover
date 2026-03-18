variable "hosted_zone_name" {
  description = "Route53 hosted zone domain name"
  type        = string

  validation {
    condition     = can(regex("^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\\.)+[a-zA-Z]{2,}$", var.hosted_zone_name))
    error_message = "The hosted_zone_name must be a valid domain name (e.g., example.com)."
  }
}

variable "project_name" {
  description = "Project name prefix for resource naming"
  type        = string
}

variable "tags" {
  description = "Common tags for all resources"
  type        = map(string)
  default     = {}
}
