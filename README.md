# Design Document: CloudFront Region Failover

## Overview

This design describes a multi-region failover architecture for Amazon CloudFront, provisioned entirely via Terraform. The system uses a single CloudFront distribution with an Origin Group containing two origins. The primary origin serves static content from S3 buckets (accessed via REST API privately through VPC interface endpoints) via ALBs and Route53 failover. The secondary origin serves dynamic content from Lambda functions, each fronted by an ALB, via Route53 failover. CloudFront automatically fails over from the primary to the secondary origin when it receives 404 HTTP errors.

### Key Design Decisions

1. **S3 REST API access via VPC Interface Endpoints** is used (not S3 static website hosting endpoints). S3 buckets are accessed privately through VPC interface endpoints, keeping all S3 traffic off the public internet. The ALB target group routes to S3 through the VPC endpoint ENI private IPs using HTTPS (port 443) to the S3 REST API.
2. **VPC Interface Endpoints for S3** are provisioned in each region to enable private connectivity from the ALB to S3. S3 buckets block all public access and only allow reads from the VPC endpoint, keeping S3 traffic off the public internet.
3. **Application Load Balancers for S3 path** sit between Route53 and S3, routing traffic through VPC interface endpoints. This allows Route53 to health-check ALBs (which are natively supported as alias targets) and provides a standard HTTP endpoint in front of S3. Each ALB uses a custom domain name matching the Route53 CNAME record.
4. **Application Load Balancers for Lambda path** sit between Route53 and Lambda function URLs. This provides standard HTTP endpoints that Route53 can health-check for failover, rather than pointing Route53 directly at Lambda function URLs. Each Lambda ALB uses a custom domain name matching the Route53 CNAME record for the Lambda origin path.
5. **Custom VPCs** are provisioned in each region (not default VPCs) to host the S3 ALB and VPC interface endpoint. The Lambda ALB also uses a custom VPC with subnets for ALB placement.
6. **Route53 failover routing** with health checks provides region-level failover for each origin type independently. For S3 origins, failover is between S3 ALBs. For Lambda origins, failover is between Lambda ALBs. Both use HTTP health checks against the ALBs.
7. **CloudFront Origin Group** provides origin-type-level failover (S3 via ALB → Lambda via ALB) on 404 errors.
8. **Terraform multi-region providers** are used via provider aliases to deploy resources in both us-east-1 and us-west-1.
9. **ALB target groups for S3** use IP-type targets pointing to the VPC interface endpoint ENI private IPs, routing traffic to S3 through the VPC endpoint rather than via DNS-resolved public S3 IPs.
10. **ALB target groups for Lambda** use `lambda` target type with direct Lambda function integration, which is the standard AWS pattern for ALB + Lambda.

## Architecture

### High-Level Architecture Diagram

```mermaid
graph TB
    User[User] --> CF[CloudFront Distribution]
    
    CF --> OG[Origin Group]
    OG -->|Primary Origin| R53_S3[Route53 DNS - S3/ALB Failover]
    OG -->|Secondary Origin<br/>on 404| R53_Lambda[Route53 DNS - Lambda/ALB Failover]
    
    R53_S3 -->|Primary| ALB_East[S3 ALB<br/>us-east-1]
    R53_S3 -->|Failover| ALB_West[S3 ALB<br/>us-west-1]
    
    ALB_East -->|via VPC Endpoint| VPCE_East[VPC Interface Endpoint<br/>S3 us-east-1]
    ALB_West -->|via VPC Endpoint| VPCE_West[VPC Interface Endpoint<br/>S3 us-west-1]
    
    VPCE_East --> S3_East[S3 Bucket<br/>us-east-1<br/>REST API Access<br/>Public Access Blocked]
    VPCE_West --> S3_West[S3 Bucket<br/>us-west-1<br/>REST API Access<br/>Public Access Blocked]
    
    R53_Lambda -->|Primary| LALB_East[Lambda ALB<br/>us-east-1]
    R53_Lambda -->|Failover| LALB_West[Lambda ALB<br/>us-west-1]
    
    LALB_East --> Lambda_East[Lambda Function<br/>us-east-1]
    LALB_West --> Lambda_West[Lambda Function<br/>us-west-1]
    
    HC_ALB_East[Health Check<br/>S3 ALB us-east-1] -.-> R53_S3
    HC_ALB_West[Health Check<br/>S3 ALB us-west-1] -.-> R53_S3
    HC_LALB_East[Health Check<br/>Lambda ALB us-east-1] -.-> R53_Lambda
    HC_LALB_West[Health Check<br/>Lambda ALB us-west-1] -.-> R53_Lambda
    
    subgraph VPC_East[Custom VPC us-east-1 - S3 Path]
        ALB_East
        VPCE_East
    end
    
    subgraph VPC_West[Custom VPC us-west-1 - S3 Path]
        ALB_West
        VPCE_West
    end
    
    subgraph LVPC_East[Custom VPC us-east-1 - Lambda Path]
        LALB_East
    end
    
    subgraph LVPC_West[Custom VPC us-west-1 - Lambda Path]
        LALB_West
    end
```

### Failover Flow

```mermaid
sequenceDiagram
    participant User
    participant CloudFront
    participant Route53_S3 as Route53 (S3/ALB)
    participant ALB_East as S3 ALB us-east-1
    participant VPCE_East as VPC Endpoint us-east-1
    participant S3_East as S3 us-east-1
    participant ALB_West as S3 ALB us-west-1
    participant VPCE_West as VPC Endpoint us-west-1
    participant S3_West as S3 us-west-1
    participant Route53_Lambda as Route53 (Lambda/ALB)
    participant LALB_East as Lambda ALB us-east-1
    participant Lambda_East as Lambda us-east-1

    User->>CloudFront: GET /
    CloudFront->>Route53_S3: Resolve primary origin
    Route53_S3->>ALB_East: Health check passes → route here
    ALB_East->>VPCE_East: Forward via VPC endpoint ENI
    VPCE_East->>S3_East: Private S3 REST API access
    S3_East-->>VPCE_East: 200 OK (index.html)
    VPCE_East-->>ALB_East: Response
    ALB_East-->>CloudFront: 200 OK
    CloudFront-->>User: 200 OK

    Note over CloudFront,ALB_East: If S3 ALB us-east-1 is unhealthy:
    CloudFront->>Route53_S3: Resolve primary origin
    Route53_S3->>ALB_West: Failover to us-west-1
    ALB_West->>VPCE_West: Forward via VPC endpoint ENI
    VPCE_West->>S3_West: Private S3 REST API access
    S3_West-->>VPCE_West: 200 OK (index.html)
    VPCE_West-->>ALB_West: Response
    ALB_West-->>CloudFront: 200 OK
    CloudFront-->>User: 200 OK

    Note over CloudFront,Route53_Lambda: If S3/ALB origin returns 404:
    CloudFront->>Route53_Lambda: Resolve secondary origin
    Route53_Lambda->>LALB_East: Health check passes → route here
    LALB_East->>Lambda_East: Forward to Lambda function
    Lambda_East-->>LALB_East: 200 OK (time + region)
    LALB_East-->>CloudFront: 200 OK
    CloudFront-->>User: 200 OK
```

## Components and Interfaces

### Terraform Project Structure

```
.
├── main.tf                  # Root module - orchestrates child modules
├── variables.tf             # Root input variables
├── outputs.tf               # Root outputs
├── providers.tf             # AWS provider configs (us-east-1, us-west-1)
├── terraform.tfvars         # Default variable values
├── modules/
│   ├── s3-static-site/      # S3 bucket with static website content
│   │   ├── main.tf
│   │   ├── variables.tf
│   │   └── outputs.tf
│   ├── alb/                 # ALB in front of S3 via VPC endpoint
│   │   ├── main.tf
│   │   ├── variables.tf
│   │   └── outputs.tf
│   ├── lambda-alb/          # ALB in front of Lambda function
│   │   ├── main.tf
│   │   ├── variables.tf
│   │   └── outputs.tf
│   ├── lambda-function/     # Lambda function with function URL
│   │   ├── main.tf
│   │   ├── variables.tf
│   │   ├── outputs.tf
│   │   └── src/
│   │       └── index.py     # Lambda handler code
│   ├── route53-failover/    # Route53 health checks + failover records
│   │   ├── main.tf
│   │   ├── variables.tf
│   │   └── outputs.tf
│   └── cloudfront/          # CloudFront distribution with origin group
│       ├── main.tf
│       ├── variables.tf
│       └── outputs.tf
└── tests/                   # Terraform tests
    └── main.tftest.hcl
```

### Component Details

#### 1. S3 Static Site Module (`modules/s3-static-site/`)

Provisions an S3 bucket configured for static website hosting with a simple index.html. The bucket blocks all public access and only allows reads from the VPC interface endpoint via S3 REST API.

**Resources:**
- `aws_s3_bucket` — the bucket itself
- `aws_s3_bucket_website_configuration` — enables static website hosting with `index.html` as index document
- `aws_s3_bucket_public_access_block` — blocks all public access (block_public_acls, block_public_policy, ignore_public_acls, restrict_public_buckets all set to true)
- `aws_s3_bucket_policy` — grants read access only to traffic originating from the VPC interface endpoint (condition on `aws:sourceVpce`)
- `aws_s3_object` — uploads `index.html` with Hello World message and region name

**Inputs:**
| Variable | Type | Description |
|----------|------|-------------|
| `bucket_name` | string | Name of the S3 bucket |
| `region_name` | string | AWS region name (for display in index.html) |
| `vpc_endpoint_id` | string | VPC interface endpoint ID for S3 (used in bucket policy condition) |
| `tags` | map(string) | Resource tags |

**Outputs:**
| Output | Description |
|--------|-------------|
| `website_endpoint` | S3 static website hosting endpoint (e.g., `bucket.s3-website-us-east-1.amazonaws.com`) |
| `bucket_arn` | ARN of the S3 bucket |


#### 2. ALB Module (`modules/alb/`) — S3 Path

Provisions a custom VPC, VPC interface endpoint for S3, and an Application Load Balancer that routes traffic to S3 through the VPC endpoint. This module creates all networking resources, the VPC endpoint, security groups, ALB, listener, and target group needed to route HTTP traffic to S3 privately via REST API.

**Resources:**
- `aws_vpc` — custom VPC with DNS support and DNS hostnames enabled
- `aws_subnet` (×2 or more) — subnets across availability zones for ALB and VPC endpoint placement
- `aws_internet_gateway` — internet gateway for the VPC (required for internet-facing ALB)
- `aws_route_table` + `aws_route_table_association` — route table with default route to internet gateway
- `aws_security_group` (ALB) — allows inbound HTTP on port 80 from all sources (`0.0.0.0/0`), allows all outbound
- `aws_security_group` (VPC Endpoint) — allows inbound HTTPS on port 443 from the ALB security group
- `aws_vpc_endpoint` — interface endpoint for S3 (`com.amazonaws.<region>.s3`) with private DNS disabled, placed in the VPC subnets
- `aws_lb` — internet-facing Application Load Balancer placed in the VPC subnets
- `aws_lb_listener` — HTTP listener on port 80, default action forwards to target group
- `aws_lb_listener_rule` — listener rule that rewrites the Host header to `{s3_bucket_name}.s3.{region}.amazonaws.com` (virtual hosted-style domain) before forwarding to the target group
- `aws_lb_target_group` — target group of type `ip`, health check configured against the S3 REST API endpoint via the VPC endpoint
- `aws_lb_target_group_attachment` — registers the VPC endpoint ENI private IPs as targets
- `data.aws_network_interface` — looks up the VPC endpoint's ENIs to get their private IP addresses

**Design Note:** The ALB target group uses IP-type targets pointing to the private IPs of the VPC interface endpoint's ENIs. The `data.aws_network_interface` data source resolves the ENI IDs from the VPC endpoint to obtain the private IPs. Traffic flows from the ALB to the VPC endpoint ENIs over HTTPS (port 443) using the S3 REST API. The ALB listener rule rewrites the Host header to the S3 bucket's virtual hosted-style domain name (`{s3_bucket_name}.s3.{region}.amazonaws.com`) so that the S3 REST API correctly identifies the target bucket when receiving requests through the VPC interface endpoint. Without this rewrite, S3 would receive the ALB's own hostname and fail to route to the correct bucket. The target group health check path should be `/` to match the S3 index document. The VPC endpoint has a security group allowing HTTPS (port 443) inbound from the ALB security group.

**Inputs:**
| Variable | Type | Description |
|----------|------|-------------|
| `name` | string | Name prefix for ALB resources |
| `s3_website_endpoint` | string | S3 static website hosting endpoint domain name (for target group host header) |
| `s3_bucket_name` | string | Name of the target S3 bucket (used to construct the virtual hosted-style domain for Host header rewrite) |
| `tags` | map(string) | Resource tags |

**Outputs:**
| Output | Description |
|--------|-------------|
| `alb_dns_name` | DNS name of the ALB (e.g., `my-alb-123456.us-east-1.elb.amazonaws.com`) |
| `alb_arn` | ARN of the ALB |
| `alb_zone_id` | Hosted zone ID of the ALB (for Route53 alias records) |
| `vpc_endpoint_id` | ID of the VPC interface endpoint for S3 (passed to S3 module for bucket policy) |

#### 3. Lambda ALB Module (`modules/lambda-alb/`) — Lambda Path

Provisions a custom VPC and an internet-facing Application Load Balancer that fronts a Lambda function. This module is simpler than the S3 ALB module — it does not need VPC interface endpoints. It uses the standard AWS ALB-Lambda integration pattern where the ALB target group has `target_type = "lambda"` and directly invokes the Lambda function.

**Resources:**
- `aws_vpc` — custom VPC with DNS support and DNS hostnames enabled
- `aws_subnet` (×2) — subnets across availability zones for ALB placement
- `aws_internet_gateway` — internet gateway for the VPC (required for internet-facing ALB)
- `aws_route_table` + `aws_route_table_association` — route table with default route to internet gateway
- `aws_security_group` (ALB) — allows inbound HTTP on port 80 from all sources (`0.0.0.0/0`), allows all outbound
- `aws_lb` — internet-facing Application Load Balancer placed in the VPC subnets
- `aws_lb_listener` — HTTP listener on port 80, default action forwards to target group
- `aws_lb_target_group` — target group of type `lambda`
- `aws_lb_target_group_attachment` — attaches the Lambda function ARN to the target group
- `aws_lambda_permission` — grants the ALB permission to invoke the Lambda function

**Design Note:** The ALB uses the native AWS ALB-Lambda integration. The target group type is `lambda`, and the Lambda function ARN is registered as a target via `aws_lb_target_group_attachment`. An `aws_lambda_permission` resource grants the Elastic Load Balancing service principal (`elasticloadbalancing.amazonaws.com`) permission to invoke the Lambda function. This is the standard AWS pattern and avoids the complexity of routing to Lambda function URLs via IP targets.

**Inputs:**
| Variable | Type | Description |
|----------|------|-------------|
| `name` | string | Name prefix for Lambda ALB resources |
| `lambda_function_arn` | string | ARN of the Lambda function to front |
| `tags` | map(string) | Resource tags |

**Outputs:**
| Output | Description |
|--------|-------------|
| `alb_dns_name` | DNS name of the Lambda ALB |
| `alb_arn` | ARN of the Lambda ALB |
| `alb_zone_id` | Hosted zone ID of the Lambda ALB (for Route53 alias records) |

#### 4. Lambda Function Module (`modules/lambda-function/`)

Provisions a Lambda function that returns the current system time and region name, with a public function URL.

**Resources:**
- `aws_lambda_function` — the function (Python 3.x runtime)
- `aws_lambda_function_url` — public function URL with `NONE` auth type
- `aws_iam_role` — Lambda execution role
- `aws_iam_role_policy_attachment` — basic execution policy

**Lambda Handler (`src/index.py`):**
```python
import json
import datetime
import os

def handler(event, context):
    return {
        "statusCode": 200,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps({
            "time": datetime.datetime.now().isoformat(),
            "region": os.environ.get("AWS_REGION", "unknown")
        })
    }
```

**Inputs:**
| Variable | Type | Description |
|----------|------|-------------|
| `function_name` | string | Name of the Lambda function |
| `tags` | map(string) | Resource tags |

**Outputs:**
| Output | Description |
|--------|-------------|
| `function_url` | The Lambda function URL endpoint |
| `function_arn` | ARN of the Lambda function |

#### 5. Route53 Failover Module (`modules/route53-failover/`)

Creates Route53 health checks and failover routing records for a pair of endpoints. This module is used twice: once for S3 ALB endpoints (S3 origin path) and once for Lambda ALB endpoints (Lambda origin path). Both use HTTP health checks since both target ALBs.

**Resources:**
- `aws_route53_health_check` (×2) — health checks for primary and secondary endpoints
- `aws_route53_record` (×2) — failover routing records (PRIMARY and SECONDARY)

**Inputs:**
| Variable | Type | Description |
|----------|------|-------------|
| `zone_id` | string | Route53 hosted zone ID |
| `record_name` | string | DNS record name (e.g., `s3-origin.example.com`) |
| `primary_endpoint` | string | Primary endpoint URL/domain for health check and record value |
| `secondary_endpoint` | string | Secondary endpoint URL/domain for health check and record value |
| `health_check_path` | string | Path for health check (default: `/`) |
| `health_check_type` | string | Health check type: `HTTP` or `HTTPS` |
| `record_type` | string | DNS record type: `CNAME` or `A` (with alias) |
| `tags` | map(string) | Resource tags |

**Outputs:**
| Output | Description |
|--------|-------------|
| `dns_name` | The Route53 failover DNS record FQDN |
| `primary_health_check_id` | Health check ID for primary endpoint |
| `secondary_health_check_id` | Health check ID for secondary endpoint |

#### 6. CloudFront Module (`modules/cloudfront/`)

Creates a CloudFront distribution with an origin group for failover. Both origins use HTTP protocol since both point to Route53 records that resolve to ALBs (S3 ALBs for primary, Lambda ALBs for secondary).

**Resources:**
- `aws_cloudfront_distribution` — distribution with origin group
  - Origin Group: failover on status code 404
  - Primary origin: Route53 S3/ALB failover DNS name (custom origin, HTTP)
  - Secondary origin: Route53 Lambda/ALB failover DNS name (custom origin, HTTP)

**Inputs:**
| Variable | Type | Description |
|----------|------|-------------|
| `primary_origin_domain` | string | Domain name for primary origin (S3/ALB Route53 record) |
| `secondary_origin_domain` | string | Domain name for secondary origin (Lambda/ALB Route53 record) |
| `failover_status_codes` | list(number) | HTTP status codes triggering failover (default: [404]) |
| `tags` | map(string) | Resource tags |

**Outputs:**
| Output | Description |
|--------|-------------|
| `distribution_id` | CloudFront distribution ID |
| `distribution_domain_name` | CloudFront distribution domain name |

### Root Module Wiring

The root `main.tf` orchestrates the modules:

1. Looks up the Route53 hosted zone via `aws_route53_zone` data source using the `hosted_zone_name` variable
2. Instantiates `alb` module twice (us-east-1 and us-west-1 providers) — this creates the custom VPC, subnets, VPC interface endpoint for S3, and the S3 ALB in each region. The `s3_bucket_name` variable is passed from the root module to each ALB instance so the listener rule can construct the virtual hosted-style domain name for the Host header rewrite.
3. Instantiates `s3-static-site` module twice (us-east-1 and us-west-1 providers), passing the `vpc_endpoint_id` output from the corresponding ALB module for the bucket policy
4. Instantiates `lambda-function` module twice (us-east-1 and us-west-1 providers)
5. Instantiates `lambda-alb` module twice (us-east-1 and us-west-1 providers), passing the `function_arn` output from the corresponding Lambda module
6. Instantiates `route53-failover` module twice:
   - Once for S3 ALB endpoints (S3 path): primary = S3 ALB us-east-1 DNS, secondary = S3 ALB us-west-1 DNS, health check type = HTTP
   - Once for Lambda ALB endpoints (Lambda path): primary = Lambda ALB us-east-1 DNS, secondary = Lambda ALB us-west-1 DNS, health check type = HTTP
7. Instantiates `cloudfront` module with the two Route53 failover DNS names as origins

**Note:** The ALB module is instantiated before the S3 module because the S3 bucket policy depends on the VPC endpoint ID output from the ALB module. The Lambda function module is instantiated before the Lambda ALB module because the Lambda ALB needs the Lambda function ARN. Both Route53 failover modules now use HTTP health checks since both target ALBs.

### Root Variables

| Variable | Type | Description |
|----------|------|-------------|
| `hosted_zone_name` | string | Route53 hosted zone domain name |
| `project_name` | string | Project name prefix for resource naming |
| `tags` | map(string) | Common tags for all resources |

## Data Models

### S3 index.html Content

```html
<!DOCTYPE html>
<html>
<head><title>Hello World</title></head>
<body>
  <h1>Hello World from ${region_name}</h1>
</body>
</html>
```

### Lambda Response Schema

```json
{
  "statusCode": 200,
  "headers": {
    "Content-Type": "application/json"
  },
  "body": {
    "time": "2024-01-15T10:30:00.000000",
    "region": "us-east-1"
  }
}
```

### CloudFront Origin Group Configuration

```hcl
origin_group {
  origin_id = "s3-lambda-failover-group"

  failover_criteria {
    status_codes = [404]
  }

  member {
    origin_id = "s3-primary"  # Route53 S3/ALB failover DNS
  }

  member {
    origin_id = "lambda-secondary"  # Route53 Lambda/ALB failover DNS
  }
}
```

### Route53 Failover Record Structure

Each failover pair consists of:
- **PRIMARY record**: Points to the us-east-1 endpoint (S3 ALB DNS for S3 path, Lambda ALB DNS for Lambda path), associated with a health check
- **SECONDARY record**: Points to the us-west-1 endpoint, associated with a health check
- Both records share the same `record_name` and use `failover_routing_policy`
- For the S3/ALB path, the record name matches the custom domain name used by the S3 ALBs
- For the Lambda/ALB path, the record name matches the custom domain name used by the Lambda ALBs

### S3 ALB Configuration

Each S3 ALB is configured as:
- **Scheme**: internet-facing
- **Listener**: HTTP on port 80, default action forwards to target group
- **Listener Rule**: rewrites the Host header to `{s3_bucket_name}.s3.{region}.amazonaws.com` before forwarding to the target group
- **Target Group**: type `ip`, targets the private IPs of the VPC interface endpoint ENIs, health check on `/`
- **Security Group (ALB)**: inbound HTTP (port 80) from `0.0.0.0/0`, all outbound allowed
- **Security Group (VPC Endpoint)**: inbound HTTPS (port 443) from the ALB security group
- **VPC**: custom VPC with DNS support and DNS hostnames enabled
- **Subnets**: custom subnets across availability zones for ALB and VPC endpoint placement
- **Internet Gateway**: attached to the VPC with a route table for internet access
- **VPC Interface Endpoint**: `com.amazonaws.<region>.s3` interface endpoint placed in the VPC subnets, private DNS disabled

### Lambda ALB Configuration

Each Lambda ALB is configured as:
- **Scheme**: internet-facing
- **Listener**: HTTP on port 80, default action forwards to target group
- **Target Group**: type `lambda`, targets the Lambda function ARN
- **Security Group (ALB)**: inbound HTTP (port 80) from `0.0.0.0/0`, all outbound allowed
- **VPC**: custom VPC with DNS support and DNS hostnames enabled
- **Subnets**: custom subnets across availability zones for ALB placement
- **Internet Gateway**: attached to the VPC with a route table for internet access
- **Lambda Permission**: grants `elasticloadbalancing.amazonaws.com` permission to invoke the Lambda function


## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: CloudFront origin group has two origins with 404 failover

*For any* valid set of input variables, the Terraform plan SHALL produce a CloudFront distribution containing exactly one origin group with two member origins, and the origin group's failover criteria SHALL include status code 404.

**Validates: Requirements 1.1, 1.2**

### Property 2: S3/ALB failover routing chain is complete

*For any* valid set of input variables, the Terraform plan SHALL produce two Route53 failover records (PRIMARY and SECONDARY) for the S3/ALB origin, each associated with an HTTP health check, where the PRIMARY record points to the S3 ALB DNS name in us-east-1 and the SECONDARY record points to the S3 ALB DNS name in us-west-1. The Route53 failover DNS record name SHALL match the custom domain name used by the S3 ALBs, and the CloudFront primary origin domain SHALL match this Route53 record name.

**Validates: Requirements 1.3, 3.5, 4.1, 4.2, 4.3, 4.5**

### Property 3: Lambda/ALB failover routing chain is complete

*For any* valid set of input variables, the Terraform plan SHALL produce two Route53 failover records (PRIMARY and SECONDARY) for the Lambda/ALB origin, each associated with an HTTP health check, where the PRIMARY record points to the Lambda ALB DNS name in us-east-1 and the SECONDARY record points to the Lambda ALB DNS name in us-west-1. The Route53 failover DNS record name SHALL match the custom domain name used by the Lambda ALBs, and the CloudFront secondary origin domain SHALL match this Route53 record name.

**Validates: Requirements 1.4, 6.3, 7.1, 7.2, 7.3**

### Property 4: S3 ALB is correctly configured with custom VPC and VPC endpoint routing

*For any* valid set of input variables, each provisioned S3 ALB SHALL be internet-facing within a custom VPC with DNS support enabled, have an HTTP listener on port 80 forwarding to a target group that routes to S3 through VPC interface endpoint ENI private IPs, have a security group allowing inbound HTTP on port 80 from all sources, and the VPC endpoint SHALL have a security group allowing inbound HTTPS on port 443 from the ALB security group.

**Validates: Requirements 3.2, 3.3, 3.4, 3.6, 3.7**

### Property 5: S3 index.html contains region-specific Hello World

*For any* region name string, the generated S3 index.html content SHALL contain both the literal text "Hello World" and the region name string.

**Validates: Requirements 2.3**

### Property 6: Lambda handler returns time and region

*For any* invocation of the Lambda handler, the response SHALL be a valid JSON object with statusCode 200, and the body SHALL contain a "time" field with an ISO 8601 formatted string and a "region" field matching the AWS_REGION environment variable.

**Validates: Requirements 5.2**

### Property 7: Hosted zone name validation accepts only valid domains

*For any* string input to the hosted_zone_name variable, the validation SHALL accept strings matching a valid domain format and reject all others.

**Validates: Requirements 8.4**

### Property 8: S3 buckets block public access and allow only VPC endpoint access

*For any* valid set of input variables, each provisioned S3 bucket SHALL have all four public access block settings enabled (block_public_acls, block_public_policy, ignore_public_acls, restrict_public_buckets), and the bucket policy SHALL grant read access only to traffic originating from the VPC interface endpoint via an `aws:sourceVpce` condition.

**Validates: Requirements 2.4, 2.5, 2.6**

### Property 9: Lambda ALB is correctly configured with Lambda integration

*For any* valid set of input variables, each provisioned Lambda ALB SHALL be internet-facing within a custom VPC, have an HTTP listener on port 80 forwarding to a target group of type `lambda` that targets the Lambda function ARN, have a security group allowing inbound HTTP on port 80 from all sources, and have an `aws_lambda_permission` granting the ALB permission to invoke the Lambda function.

**Validates: Requirements 6.1, 6.2, 6.4**

## Error Handling

### CloudFront Origin Group Failover

- CloudFront origin group is configured to failover from the primary (S3 via ALB) origin to the secondary (Lambda via ALB) origin when the primary returns HTTP 404.
- This handles scenarios where S3 content is missing or where the S3 ALB cannot reach S3.

### Route53 Health Check Failover

- Each Route53 failover pair has health checks on both endpoints.
- For the S3/ALB path: health checks monitor the S3 ALB endpoints via HTTP. If the primary S3 ALB (us-east-1) fails its health check, Route53 routes to the secondary S3 ALB (us-west-1).
- For the Lambda/ALB path: health checks monitor the Lambda ALB endpoints via HTTP. If the primary Lambda ALB (us-east-1) fails its health check, Route53 routes to the secondary Lambda ALB (us-west-1).
- Health check failure threshold and interval use Route53 defaults (3 failures, 30-second interval).

### S3 ALB Health Checks

- The S3 ALB target group health check monitors the S3 REST API endpoint via the VPC interface endpoint on path `/`.
- If the VPC endpoint or S3 becomes unreachable, the ALB target will be marked unhealthy, and the ALB will return 502/503 errors, which will cause the Route53 health check to fail and trigger failover.

### Lambda ALB Health Checks

- The Lambda ALB target group health check monitors the Lambda function via the native ALB-Lambda integration.
- If the Lambda function becomes unreachable or returns errors, the ALB target will be marked unhealthy, causing the Route53 health check to fail and trigger failover to the other region's Lambda ALB.

### Lambda Error Handling

- The Lambda function uses a try/except block to catch unexpected errors and return a 500 status with error details.
- Lambda function URL is configured with `NONE` auth type for public access.

### S3 Access Errors

- S3 returns 404 for missing objects.
- This error propagates through the VPC endpoint and ALB to CloudFront, triggering the origin group failover to the Lambda/ALB origin.

### Terraform Error Handling

- Terraform `lifecycle` blocks can be used for safe resource replacement.
- Variables include validation blocks for required formats (e.g., hosted zone name must be a valid domain).

## Testing Strategy

### Dual Testing Approach

This project uses both unit tests and property-based tests for comprehensive coverage.

#### Unit Tests

Unit tests verify specific examples and edge cases:

- **Terraform Validate**: `terraform validate` confirms HCL syntax and configuration correctness.
- **Terraform Plan Smoke Test**: A plan with example variable values succeeds without errors.
- **Lambda Handler Unit Test**: Invoke the Python handler with a mock event and verify the response structure.
- **Lambda Error Handling Test**: Invoke the handler with conditions that cause errors and verify 500 response (edge case from 5.4).
- **S3 Content Test**: Verify the generated index.html template produces valid HTML with expected content for a specific region.
- **S3 ALB Module Structure Test**: Verify S3 ALB resources (custom VPC, subnets, internet gateway, VPC endpoint, security groups, listener, target group) are present in the plan.
- **Lambda ALB Module Structure Test**: Verify Lambda ALB resources (custom VPC, subnets, internet gateway, security group, listener, lambda target group, lambda permission) are present in the plan.
- **Output Existence Test**: Verify all required outputs (CloudFront domain, distribution ID, S3 endpoints, Lambda URLs, S3 ALB DNS names, Lambda ALB DNS names) are present.

#### Property-Based Tests

Property-based tests verify universal properties across generated inputs. Use `pytest` with `hypothesis` for the Lambda handler tests and S3 content tests, and Terraform's built-in test framework (`terraform test`) for infrastructure properties.

**Property-Based Testing Library**: `hypothesis` (Python) for Lambda function and S3 content tests; `terraform test` for infrastructure validation.

**Configuration**: Each property test runs a minimum of 100 iterations (for hypothesis-based tests).

**Test Tagging**: Each test must include a comment referencing its design property:
- Format: `Feature: cloudfront-region-failover, Property {number}: {property_text}`

#### Property Test Mapping

| Property | Test Type | Tool |
|----------|-----------|------|
| Property 1: CloudFront origin group config | Terraform test | `terraform test` |
| Property 2: S3/ALB failover routing chain | Terraform test | `terraform test` |
| Property 3: Lambda/ALB failover routing chain | Terraform test | `terraform test` |
| Property 4: S3 ALB with custom VPC and VPC endpoint | Terraform test | `terraform test` |
| Property 5: S3 index.html content | Property-based test | `hypothesis` |
| Property 6: Lambda handler response | Property-based test | `hypothesis` |
| Property 7: Hosted zone name validation | Property-based test | `hypothesis` |
| Property 8: S3 private access via VPC endpoint | Terraform test | `terraform test` |
| Property 9: Lambda ALB with Lambda integration | Terraform test | `terraform test` |

#### Test File Structure

```
tests/
├── main.tftest.hcl           # Terraform tests for Properties 1-4, 8-9
├── test_s3_content.py         # Hypothesis tests for Property 5
├── test_lambda_handler.py     # Hypothesis tests for Property 6
└── test_validation.py         # Hypothesis tests for Property 7
```

#### Example Property Test (Property 6)

```python
# Feature: cloudfront-region-failover, Property 6: Lambda handler returns time and region
from hypothesis import given, settings, strategies as st
import json, os

@settings(max_examples=100)
@given(region=st.text(min_size=1, max_size=20, alphabet=st.characters(whitelist_categories=('L', 'N', 'Pd'))))
def test_lambda_handler_returns_time_and_region(region):
    os.environ["AWS_REGION"] = region
    from src.index import handler
    result = handler({}, None)
    assert result["statusCode"] == 200
    body = json.loads(result["body"])
    assert "time" in body
    assert body["region"] == region
```

#### Example Terraform Test (Property 9)

```hcl
# Feature: cloudfront-region-failover, Property 9: Lambda ALB is correctly configured with Lambda integration
run "lambda_alb_configuration" {
  command = plan

  assert {
    condition     = aws_lb.main.internal == false
    error_message = "Lambda ALB must be internet-facing"
  }

  assert {
    condition     = aws_lb_listener.http.port == 80
    error_message = "Lambda ALB listener must be on port 80"
  }

  assert {
    condition     = aws_lb_listener.http.protocol == "HTTP"
    error_message = "Lambda ALB listener must use HTTP protocol"
  }

  assert {
    condition     = aws_lb_target_group.lambda.target_type == "lambda"
    error_message = "Lambda ALB target group must be of type lambda"
  }
}
```
