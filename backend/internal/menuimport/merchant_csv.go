package menuimport

import (
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

const (
	MerchantCSVMaxBytes = 128 * 1024
	MerchantCSVMaxRows  = 500
)

type MerchantItem struct {
	Name       string `json:"name"`
	Category   string `json:"category"`
	PricePaise int64  `json:"price_paise"`
	Vegetarian bool   `json:"vegetarian"`
}

var rupeesPattern = regexp.MustCompile(`^[0-9]{1,6}(\.[0-9]{1,2})?$`)

func ParseMerchantCSV(input string) ([]MerchantItem, error) {
	if len(input) > MerchantCSVMaxBytes || !utf8.ValidString(input) {
		return nil, errors.New("Choose a UTF-8 CSV file no larger than 128 KB.")
	}
	r := csv.NewReader(strings.NewReader(strings.TrimPrefix(input, "\uFEFF")))
	r.FieldsPerRecord = 4
	header, err := r.Read()
	if err != nil || strings.Join(header, ",") != "name,category,price_inr,diet" {
		return nil, errors.New("Use the header name,category,price_inr,diet.")
	}
	items := make([]MerchantItem, 0)
	for {
		record, err := r.Read()
		if err == io.EOF {
			break
		}
		if err != nil {
			var parseErr *csv.ParseError
			if errors.As(err, &parseErr) {
				return nil, fmt.Errorf("Line %d: enter four CSV columns; put quotes around any value containing a comma.", parseErr.StartLine)
			}
			return nil, errors.New("Could not read the CSV.")
		}
		if len(items) == MerchantCSVMaxRows {
			return nil, errors.New("Import at most 500 dishes at a time.")
		}
		line, _ := r.FieldPos(0)
		name, category := strings.TrimSpace(record[0]), strings.TrimSpace(record[1])
		if !validLabel(name) || !validLabel(category) {
			return nil, fmt.Errorf("Line %d: dish and category must each have 1–80 characters on a single line.", line)
		}
		price := strings.TrimSpace(record[2])
		if !rupeesPattern.MatchString(price) {
			return nil, fmt.Errorf("Line %d: enter a price from 0 to 999999.99 with at most two decimal places (e.g. 49.50).", line)
		}
		rupees, fraction, _ := strings.Cut(price, ".")
		whole, _ := strconv.ParseInt(rupees, 10, 64)
		cents, _ := strconv.ParseInt((fraction + "00")[:2], 10, 64)
		diet := strings.ToLower(strings.TrimSpace(record[3]))
		if diet != "veg" && diet != "non-veg" {
			return nil, fmt.Errorf("Line %d: use veg or non-veg for diet.", line)
		}
		items = append(items, MerchantItem{name, category, whole*100 + cents, diet == "veg"})
	}
	if len(items) == 0 {
		return nil, errors.New("Include at least one dish under the header.")
	}
	return items, nil
}

func validLabel(s string) bool {
	return s != "" && utf8.RuneCountInString(s) <= 80 && strings.IndexFunc(s, unicode.IsControl) < 0
}
