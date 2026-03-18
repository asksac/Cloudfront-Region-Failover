# Requirements Document: CloudFront Region Failover

## Overview

This feature deploys a multi-region failover strategy for Amazon CloudFront using Terraform. The architecture uses a single CloudFront distribution with an Origin Group that has 2 custom origins. The secondary origin is called when the primary origin returns a 404 http error. 

The primary origin points to a Route53 DNS record which uses health check and failover strategy with 2 public ALBs across 2 different AWS regions: us-east-1 and us-west-1. Each ALB targets a static website hosted using an S3 bucket in that region, which is accessed via REST API privately through a VPC interface endpoint. The S3 bucket is configured to serve static website content with a simple index.html file showing a Hello World message along with its region name. Both ALBs use the same custom domain name that matches the Route53 CNAME record name. When forwarding requests to S3, the ALB listener rule must rewrite the host header to match target S3 bucket using virtual hosted‐style. 

The secondary origin points to another Route53 DNS record which uses health check and failover strategy across 2 Lambda function URLs each fronted by an ALB. Each ALB and Lambda function pair is deployed across 2 different regions: us-east-1 and us-west-1. The Lamba function returns the current system time and region name. 

The Terraform project is structured as a reusable module that provisions CloudFront distributions with origin failover, S3 bucket and Lambda function across two regions. Terraform module should use variables for all configurable items, such as Route53 hosted zone name.

## Glossary

- **CloudFront_Distribution**: An Amazon CloudFront content delivery distribution that caches and serves content from origin servers to end users.
- **Origin_Group**: A CloudFront configuration that defines a primary and secondary origin, enabling automatic failover when the primary origin returns specified HTTP error codes.
- **S3_Static_Site**: An Amazon S3 bucket configured with static website content, accessed via S3 REST API privately through a VPC interface endpoint. Public access is blocked; only the VPC endpoint is allowed to read objects.
- **ALB**: An Application Load Balancer that serves as an internet-facing HTTP endpoint. For the S3 path, the ALB routes traffic to S3 through VPC interface endpoint ENI private IPs. For the Lambda path, the ALB sits in front of a Lambda function URL, providing a standard HTTP endpoint for Route53 health checks and failover.
- **Lambda_Function**: An AWS Lambda function that returns the current system time and region name as a JSON response, fronted by a Lambda function URL.
- **Route53_Failover**: A Route53 DNS failover routing configuration with health checks that directs traffic to a primary endpoint and fails over to a secondary endpoint when the primary is unhealthy.
- **VPC_Interface_Endpoint**: An AWS VPC interface endpoint for S3 that enables private connectivity from the ALB to S3 without traversing the public internet.
- **Terraform_Module**: A reusable Terraform configuration that provisions a specific set of AWS resources with configurable input variables.
- **Lambda_ALB**: An Application Load Balancer deployed in front of a Lambda function URL, providing a standard HTTP endpoint that Route53 can health-check and use for failover routing.

## Requirements

### Requirement 1: CloudFront Distribution with Origin Group Failover

**User Story:** As a platform engineer, I want a CloudFront distribution with origin group failover, so that end users are automatically served from a secondary origin when the primary origin fails.

#### Acceptance Criteria

1. THE CloudFront_Distribution SHALL contain exactly one Origin_Group with two member origins.
2. WHEN the primary origin returns HTTP status code 404, THE Origin_Group SHALL route the request to the secondary origin.
3. THE Origin_Group SHALL use the Route53_Failover DNS record for the S3/ALB path as the primary origin domain.
4. THE Origin_Group SHALL use the Route53_Failover DNS record for the Lambda/ALB path as the secondary origin domain.

### Requirement 2: S3 Static Website Hosting with Private VPC Endpoint Access

**User Story:** As a platform engineer, I want S3 buckets configured with static website content accessible only via VPC interface endpoints, so that website content is served privately without public S3 access.

#### Acceptance Criteria

1. THE S3_Static_Site SHALL be provisioned in each of the two regions: us-east-1 and us-west-1.
2. THE S3_Static_Site SHALL be configured with static website hosting enabled and `index.html` as the index document.
3. THE S3_Static_Site SHALL contain an `index.html` file displaying a "Hello World" message along with the region name.
4. THE S3_Static_Site SHALL block all public access by enabling block_public_acls, block_public_policy, ignore_public_acls, and restrict_public_buckets.
5. THE S3_Static_Site SHALL have a bucket policy granting `s3:GetObject` access only to traffic originating from the VPC_Interface_Endpoint using an `aws:sourceVpce` condition.
6. THE S3_Static_Site SHALL be accessed via S3 REST API privately through the VPC_Interface_Endpoint, not via public S3 endpoints.

### Requirement 3: ALB for S3 Origin Path with VPC Endpoint Routing

**User Story:** As a platform engineer, I want ALBs routing traffic to S3 through VPC interface endpoints, so that S3 content is served through a standard HTTP endpoint that Route53 can health-check.

#### Acceptance Criteria

1. THE ALB SHALL be provisioned in each of the two regions: us-east-1 and us-west-1.
2. THE ALB SHALL be internet-facing and placed within a custom VPC with DNS support and DNS hostnames enabled.
3. THE ALB SHALL have an HTTP listener on port 80 that forwards traffic to a target group.
4. THE ALB target group SHALL be of type `ip` and SHALL register the VPC_Interface_Endpoint ENI private IP addresses as targets, routing traffic to S3 through the VPC endpoint.
5. THE ALB in each region SHALL use the same custom domain name that matches the Route53_Failover CNAME record name for the S3 origin path.
6. THE ALB security group SHALL allow inbound HTTP traffic on port 80 from all sources and allow all outbound traffic.
7. THE VPC_Interface_Endpoint security group SHALL allow inbound HTTPS traffic on port 443 from the ALB security group.
8. WHEN forwarding requests to S3 through the VPC_Interface_Endpoint, THE ALB listener rule SHALL rewrite the Host header to the target S3 bucket's virtual hosted-style domain name (e.g., `bucketname.s3.region.amazonaws.com`).

### Requirement 4: Route53 Failover for S3/ALB Origin

**User Story:** As a platform engineer, I want Route53 failover routing between ALBs in two regions, so that traffic is automatically redirected to a healthy ALB when one region becomes unavailable.

#### Acceptance Criteria

1. THE Route53_Failover SHALL create a PRIMARY failover record pointing to the ALB DNS name in us-east-1.
2. THE Route53_Failover SHALL create a SECONDARY failover record pointing to the ALB DNS name in us-west-1.
3. THE Route53_Failover SHALL create health checks for both the primary and secondary ALB endpoints using HTTP.
4. WHEN the primary ALB health check fails, THE Route53_Failover SHALL route traffic to the secondary ALB.
5. THE Route53_Failover record name SHALL match the custom domain name used by the ALBs.

### Requirement 5: Lambda Function with Function URL

**User Story:** As a platform engineer, I want Lambda functions that return system time and region, so that the secondary origin can serve dynamic content when the primary S3 origin is unavailable.

#### Acceptance Criteria

1. THE Lambda_Function SHALL be provisioned in each of the two regions: us-east-1 and us-west-1.
2. THE Lambda_Function SHALL return a JSON response containing the current system time in ISO 8601 format and the AWS region name.
3. THE Lambda_Function SHALL have a public function URL configured with `NONE` auth type.
4. IF the Lambda_Function encounters an unexpected error, THEN THE Lambda_Function SHALL return an HTTP 500 status code with error details.

### Requirement 6: ALB for Lambda Origin Path

**User Story:** As a platform engineer, I want ALBs in front of Lambda function URLs, so that Route53 can health-check and failover between Lambda endpoints using standard HTTP endpoints.

#### Acceptance Criteria

1. THE Lambda_ALB SHALL be provisioned in each of the two regions: us-east-1 and us-west-1, each fronting the Lambda function URL in that region.
2. THE Lambda_ALB SHALL be internet-facing and have an HTTP listener that forwards traffic to the Lambda function URL.
3. THE Lambda_ALB in each region SHALL use the same custom domain name that matches the Route53_Failover CNAME record name for the Lambda origin path.
4. THE Lambda_ALB security group SHALL allow inbound HTTP traffic on port 80 from all sources and allow all outbound traffic.

### Requirement 7: Route53 Failover for Lambda/ALB Origin

**User Story:** As a platform engineer, I want Route53 failover routing between Lambda ALBs in two regions, so that traffic is automatically redirected to a healthy Lambda ALB when one region becomes unavailable.

#### Acceptance Criteria

1. THE Route53_Failover SHALL create a PRIMARY failover record pointing to the Lambda_ALB DNS name in us-east-1.
2. THE Route53_Failover SHALL create a SECONDARY failover record pointing to the Lambda_ALB DNS name in us-west-1.
3. THE Route53_Failover SHALL create health checks for both the primary and secondary Lambda_ALB endpoints using HTTP.
4. WHEN the primary Lambda_ALB health check fails, THE Route53_Failover SHALL route traffic to the secondary Lambda_ALB.

### Requirement 8: Terraform Module Structure

**User Story:** As a platform engineer, I want the Terraform project structured as reusable modules with configurable variables, so that the infrastructure can be easily customized and maintained.

#### Acceptance Criteria

1. THE Terraform_Module SHALL use variables for all configurable items including Route53 hosted zone name, project name, and resource tags.
2. THE Terraform_Module SHALL use provider aliases to deploy resources in both us-east-1 and us-west-1.
3. THE Terraform_Module SHALL output the CloudFront distribution domain name, distribution ID, S3 website endpoints, Lambda function URLs, and ALB DNS names.
4. THE Terraform_Module SHALL validate the `hosted_zone_name` variable to ensure it matches a valid domain format.
