variable "function_name" {
  description = "Name of the Lambda function"
  type        = string
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}
