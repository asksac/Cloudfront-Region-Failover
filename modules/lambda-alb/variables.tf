variable "name" {
  description = "Name prefix for Lambda ALB resources"
  type        = string
}

variable "lambda_function_arn" {
  description = "ARN of the Lambda function to front"
  type        = string
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}
