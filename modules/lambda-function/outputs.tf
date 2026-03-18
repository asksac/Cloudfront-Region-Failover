output "function_url" {
  description = "The Lambda function URL endpoint"
  value       = aws_lambda_function_url.this.function_url
}

output "function_arn" {
  description = "ARN of the Lambda function"
  value       = aws_lambda_function.this.arn
}
