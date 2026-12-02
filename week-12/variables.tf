variable "aws_region" {
  default = "us-west-1"
}

variable "account_id" {
  default = "239124108981"
}

variable "alert_email" {
  description = "CloudWatch alert email"
  type        = string
}

variable "active_color" {
  description = "Current online traffic target environment: blue or green"
  default     = "blue"
}

variable "blue_image_tag" {
  default = "v1-blue"
}

variable "green_image_tag" {
  default = "v1-blue"
}

variable "blue_desired_count" {
  default = 2
}

variable "green_desired_count" {
  default = 0
}