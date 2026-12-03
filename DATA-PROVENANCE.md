# Test-data provenance

`sales-small.parquet` is a 250,000-row subset of the synthetic TPC-DS `catalog_sales` data published in the AWS S3 location below:

`s3://blogpost-sparkoneks-us-east-1/blog/BLOG_TPCDS-TEST-3T-partitioned/catalog_sales/`

The subset takes the first 250,000 physical rows from the saved source file in partition `cs_sold_date_sk=2451545` (1 January 2000). It isn't a random sample. The preparation record identifies the partition but doesn't retain the original object's full key; this is a provenance limitation. The supplied subset's checksum identifies the exact input for reproducing this experiment.

- Rows: 250,000
- Bytes: 18,845,211
- Physical columns: 33
- Compression: Snappy
- SHA-256: `d28bffe9e85d53ea29ab727ea11c5b455bc21bb45ce05a75c01510583a8f96f8`

This repository does not claim ownership of the source dataset or designate it public domain. Applicable source-data terms remain with their respective owners. These two queries are an exploratory engine comparison, not an audited TPC-DS benchmark.
